import Foundation
import Foundation_iOS
import NovaAuth
import Operation_iOS

final class ExchangerOrderTracker {
    let apiClient: ExchangerApiClientProtocol
    let store: SwapHistoryStoreProtocol
    let settler: ExchangerOrderSettling
    let applicationHandler: ApplicationHandlerProtocol
    let operationQueue: OperationQueue
    let timeProvider: () -> Date
    let isApplicationActive: () -> Bool
    let logger: LoggerProtocol

    let lostConnectionOrders = Observable<Set<UUID>>(state: [])

    private let mutex = NSLock()
    private var scheduler: SchedulerProtocol?
    private var isActivated = false
    private var isAppActive = false
    private var orders: [UUID: Check] = [:]
    private var pendingDeposits: [UUID: String] = [:]
    private var checkingIds: Set<UUID> = []
    private var settledIds: Set<UUID> = []
    private var failureStreaks: [UUID: Int] = [:]
    private var lostIds: Set<UUID> = []
    private var observers: [ObjectIdentifier: Observer] = [:]

    init(
        apiClient: ExchangerApiClientProtocol,
        store: SwapHistoryStoreProtocol,
        settler: ExchangerOrderSettling,
        applicationHandler: ApplicationHandlerProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> Date,
        isApplicationActive: @escaping () -> Bool,
        logger: LoggerProtocol
    ) {
        self.apiClient = apiClient
        self.store = store
        self.settler = settler
        self.applicationHandler = applicationHandler
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        self.isApplicationActive = isApplicationActive
        self.logger = logger

        scheduler = Scheduler(with: self, callbackQueue: .global(qos: .utility))
    }
}

// MARK: - ExchangerOrderTracking

extension ExchangerOrderTracker: ExchangerOrderTracking {
    func activate() {
        mutex.lock()

        guard !isActivated else {
            mutex.unlock()
            return
        }

        isActivated = true
        isAppActive = isApplicationActive()
        mutex.unlock()

        applicationHandler.delegate = self

        execute(
            wrapper: store.createUnsettledRecordsWrapper().mapped { [weak self] in self?.intake($0) },
            inOperationQueue: operationQueue,
            runningCallbackIn: nil
        ) { [weak self] result in
            if case let .failure(error) = result {
                self?.logger.error("Exchanger orders: load failed \(error)")
            }
        }
    }

    func register(_ record: SwapHistoryRecord) {
        intake([record])
    }

    func createOrderStatusWrapper(
        for recordId: UUID,
        orderId: String,
        intent: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus> {
        // The tracker can outlive a removed wallet. Use only the key still present in history.
        let recordWrapper = store.createRecordWrapper(for: recordId)
        let statusWrapper = OperationCombiningService<ExchangerOrderStatus>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [apiClient] in
            let record = try recordWrapper.targetOperation.extractNoCancellableResultData()

            guard let order = record?.order, order.orderId == orderId, let key = order.orderKey else {
                return .createWithError(ExchangerApiError.orderNotFound)
            }

            return apiClient.createOrderStatusWrapper(orderId: orderId, orderKey: key, intent: intent)
        }

        statusWrapper.addDependency(wrapper: recordWrapper)

        return statusWrapper.insertingHead(operations: recordWrapper.allOperations)
    }

    func isAwaitingDeposit(for recordId: UUID, orderId: String) -> Bool {
        mutex.lock()
        defer { mutex.unlock() }

        return pendingDeposits[recordId] == orderId
    }

    func observe(_ recordId: UUID, by owner: AnyObject) {
        let now = timeProvider()
        let key = ObjectIdentifier(owner)

        mutex.lock()

        var observer = observers[key].flatMap { $0.owner === owner ? $0 : nil } ?? Observer(owner: owner)
        observer.recordIds.insert(recordId)
        observers[key] = observer

        let checks = prepareChecks { $0 == recordId && $1.tracked.isCheckDue(at: now) }
        rescheduleLocked()
        mutex.unlock()

        run(checks)
    }

    func stopObserving(by owner: AnyObject) {
        mutex.lock()
        observers[ObjectIdentifier(owner)] = nil
        rescheduleLocked()
        mutex.unlock()
    }
}

// MARK: - Private

private extension ExchangerOrderTracker {
    struct Observer {
        weak var owner: AnyObject?
        var recordIds: Set<UUID> = []
    }

    struct Check {
        let recordId: UUID
        let orderId: String
        var tracked: ExchangerOrderTrackedState
    }

    func intake(_ records: [SwapHistoryRecord]) {
        let now = timeProvider()

        mutex.lock()

        var finalIds: [UUID] = []

        for record in records {
            guard
                let order = record.order, !settledIds.contains(record.localId),
                order.state.isFinal || order.orderKey != nil else {
                continue
            }

            if order.state != .awaitingDeposit || order.localPhase != .depositSigning {
                pendingDeposits[record.localId] = nil
            } else if orders[record.localId] == nil {
                pendingDeposits[record.localId] = order.orderId
            }

            if order.state.isFinal {
                if order.finalHandledAt == nil {
                    settledIds.insert(record.localId)
                    finalIds.append(record.localId)
                }
            } else if orders[record.localId] == nil {
                orders[record.localId] = Check(recordId: record.localId, orderId: order.orderId, tracked: order.tracked)
            }
        }

        let recordIds = Set(records.map(\.localId))
        let checks = prepareChecks { recordIds.contains($0) && $1.tracked.isCheckDue(at: now) }
        rescheduleLocked()
        mutex.unlock()

        finalIds.forEach(settler.settle)
        run(checks)
    }

    func prepareChecks(where predicate: (UUID, Check) -> Bool) -> [Check] {
        guard isAppActive else {
            return []
        }

        let dueOrders = orders.filter { !checkingIds.contains($0.key) && predicate($0.key, $0.value) }
        checkingIds.formUnion(dueOrders.keys)

        return Array(dueOrders.values)
    }

    func run(_ checks: [Check]) {
        for check in checks {
            let statusWrapper = createOrderStatusWrapper(
                for: check.recordId,
                orderId: check.orderId,
                intent: .background
            )

            let saveWrapper = OperationCombiningService<ExchangerOrderCheckOutcome>.compoundNonOptionalWrapper(
                operationQueue: operationQueue
            ) { [weak self, store, timeProvider] in
                let outcome = check.tracked.resolving(
                    statusWrapper.targetOperation.result,
                    orderId: check.orderId,
                    now: timeProvider()
                )

                guard case let .updated(tracked) = outcome else {
                    return .createWithResult(outcome)
                }

                // A failed or delayed database write must never keep a closed order eligible for funding.
                if tracked.state != .awaitingDeposit {
                    self?.revokeDeposit(for: check.recordId)
                }

                return store.createTrackedStateSaveWrapper(for: check.recordId, tracked: tracked)
                    .mapped { $0 ? outcome : .removed }
            }

            saveWrapper.addDependency(wrapper: statusWrapper)

            let completionOperation = ClosureOperation<Void> { [weak self] in
                let result = saveWrapper.targetOperation.result ?? .failure(BaseOperationError.parentOperationCancelled)
                self?.complete(check, result: result)
            }

            completionOperation.addDependency(saveWrapper.targetOperation)

            operationQueue.addOperations(
                statusWrapper.allOperations + saveWrapper.allOperations + [completionOperation],
                waitUntilFinished: false
            )
        }
    }

    func revokeDeposit(for recordId: UUID) {
        mutex.lock()
        pendingDeposits[recordId] = nil
        mutex.unlock()
    }

    func complete(_ check: Check, result: Result<ExchangerOrderCheckOutcome, Error>) {
        let recordId = check.recordId
        let now = timeProvider()
        var isSettling = false

        mutex.lock()

        checkingIds.remove(recordId)

        switch result {
        case .success(.failed):
            failureStreaks[recordId, default: 0] += 1
            let isObserved = observedIdsLocked().contains(recordId)
            orders[recordId]?.tracked.nextCheckAt = check.tracked.retryDate(isObserved: isObserved, now: now)
        case let .success(.updated(tracked)):
            failureStreaks[recordId] = nil
            orders[recordId]?.tracked = tracked

            if tracked.state.isFinal {
                orders[recordId] = nil
                isSettling = settledIds.insert(recordId).inserted
            }
        case .success(.removed):
            pendingDeposits[recordId] = nil
            failureStreaks[recordId] = nil
            orders[recordId] = nil
        case let .failure(error):
            logger.error("Exchanger record \(recordId): check not stored \(error)")
            failureStreaks[recordId] = nil
            orders[recordId]?.tracked.nextCheckAt = check.tracked.retryDate(isObserved: false, now: now)
        }

        publishLostLocked()
        rescheduleLocked()
        mutex.unlock()

        if isSettling {
            settler.settle(recordId)
        }
    }

    func observedIdsLocked() -> Set<UUID> {
        observers = observers.filter { $0.value.owner != nil }

        return observers.values.reduce(into: Set<UUID>()) { $0.formUnion($1.recordIds) }
    }

    func publishLostLocked() {
        let lost = Set(failureStreaks.filter { $0.value >= ExchangerOrderSchedule.lostConnectionStreak }.keys)

        guard lost != lostIds else {
            return
        }

        lostIds = lost

        // lostConnectionOrders is mutated on main only
        DispatchQueue.main.async { [lostConnectionOrders] in
            lostConnectionOrders.state = lost
        }
    }

    func rescheduleLocked() {
        let now = timeProvider()
        let observedIds = observedIdsLocked()

        let nextCheckAt = orders
            .filter { observedIds.contains($0.key) && !checkingIds.contains($0.key) }
            .map { $0.value.tracked.checkDate(at: now) }
            .min()

        guard isAppActive, let nextCheckAt else {
            scheduler?.cancel()
            return
        }

        scheduler?.notifyAfter(max(0, nextCheckAt.timeIntervalSince(now)))
    }
}

// MARK: - SchedulerDelegate

extension ExchangerOrderTracker: SchedulerDelegate {
    func didTrigger(scheduler _: SchedulerProtocol) {
        let now = timeProvider()

        mutex.lock()

        let observedIds = observedIdsLocked()
        let checks = prepareChecks { observedIds.contains($0) && $1.tracked.isCheckDue(at: now) }
        rescheduleLocked()
        mutex.unlock()

        run(checks)
    }
}

// MARK: - ApplicationHandlerDelegate

extension ExchangerOrderTracker: ApplicationHandlerDelegate {
    func didReceiveDidBecomeActive(notification _: Notification) {
        let now = timeProvider()

        mutex.lock()
        isAppActive = true
        let checks = prepareChecks { $1.tracked.isCheckDue(at: now) }
        rescheduleLocked()
        mutex.unlock()

        run(checks)
    }

    func didReceiveWillResignActive(notification _: Notification) {
        mutex.lock()
        isAppActive = false
        rescheduleLocked()
        mutex.unlock()
    }
}
