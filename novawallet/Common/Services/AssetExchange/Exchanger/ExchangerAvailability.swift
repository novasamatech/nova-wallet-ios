import Foundation
import Foundation_iOS
import NovaAuth
import Operation_iOS

enum ExchangerRegionState: Equatable {
    case none
    case available
    case refused
}

struct ExchangerAvailabilityState: Equatable {
    let region: ExchangerRegionState
    let catalogue: ExchangerAssetList?
    var isRefreshing = false
    var hasStarted = false
}

protocol ExchangerAvailabilityProtocol: AnyObject {
    func refresh()
    func refreshIfNeeded()
    func refreshCatalogueIfStale()
    func refuseRegion(for sendMark: ExchangerSendMark)

    func subscribe(
        _ target: AnyObject,
        notifyingIn queue: DispatchQueue,
        onChange: @escaping (ExchangerAvailabilityState) -> Void
    )

    func unsubscribe(_ target: AnyObject)
}

final class ExchangerAvailability {
    static let shared = ExchangerAvailability(
        client: ExchangerApiClient.shared,
        applicationHandler: ApplicationHandler(),
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        timeProvider: MonotonicClock.now,
        logger: Logger.shared
    )

    let client: ExchangerApiClientProtocol
    let applicationHandler: ApplicationHandlerProtocol
    let operationQueue: OperationQueue
    let timeProvider: () -> TimeInterval
    let logger: LoggerProtocol

    private let mutex = NSLock()
    private let state = Observable(state: ExchangerAvailabilityState(region: .none, catalogue: nil))
    private var isStarted = false
    private var isInBackground = false
    private var retryScheduler: Scheduler?
    private var retryAttempt = 0
    private var retryNotBefore: TimeInterval = 0
    private var catalogueIntent: NovaAuthDemandIntent?
    private var pendingChecks: [ObjectIdentifier: NovaAuthDemandIntent] = [:]
    private var pendingDemand = (check: false, catalogue: false)
    private var retryIntent: NovaAuthDemandIntent = .background
    private var appliedCheck: UInt64 = 0

    init(
        client: ExchangerApiClientProtocol,
        applicationHandler: ApplicationHandlerProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> TimeInterval,
        logger: LoggerProtocol
    ) {
        self.client = client
        self.applicationHandler = applicationHandler
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        self.logger = logger

        applicationHandler.delegate = self
    }
}

// MARK: Private

private extension ExchangerAvailability {
    enum Refresh {
        case opening, picker, catalogue, foreground, retry
    }

    var hasObservers: Bool {
        state.observers.contains { $0.owner != nil }
    }

    func refreshLocked(for trigger: Refresh) {
        let intent: NovaAuthDemandIntent = trigger == .foreground || trigger == .retry ? .background : .userDriven
        if intent == .userDriven, catalogueIntent == .background {
            pendingDemand.catalogue = true
        }
        if trigger == .picker, pendingChecks.values.contains(.background), !pendingChecks.values.contains(.userDriven) {
            pendingDemand.check = true
        }

        let current = state.state
        let needsCheck = switch trigger {
        case .opening, .foreground:
            true
        case .picker, .retry:
            current.region == .none && pendingChecks.isEmpty
        case .catalogue:
            false
        }

        let needsCatalogue = catalogueIntent == nil && (current.catalogue.map {
            trigger != .foreground && timeProvider() >= $0.freshUntil
        } ?? true)

        guard needsCheck || needsCatalogue else { return }

        if trigger != .retry { retryAttempt = 0 }
        startRefresh(check: needsCheck, catalogue: needsCatalogue, intent: intent)
    }

    func startRefresh(check: Bool, catalogue: Bool, intent: NovaAuthDemandIntent) {
        cancelRetry()
        let current = state.state
        if !current.isRefreshing || (intent == .userDriven && retryIntent != intent) {
            retryNotBefore = 0
            retryIntent = intent
        }

        state.state = ExchangerAvailabilityState(
            region: current.region,
            catalogue: catalogue && current.region == .none ? nil : current.catalogue,
            isRefreshing: true,
            hasStarted: isStarted
        )

        if check { sendCheck(intent: intent) }
        if catalogue { loadCatalogue(intent: intent) }
    }

    func sendCheck(intent: NovaAuthDemandIntent) {
        if intent == .userDriven { pendingDemand.check = false }
        let sendMark = ExchangerSendMark()
        pendingChecks[ObjectIdentifier(sendMark)] = intent

        let checkWrapper = client.createRegionCheckWrapper(intent: intent, sendMark: sendMark)

        let applyOperation = ClosureOperation<Void> { [weak self] in
            do {
                let answer = try checkWrapper.targetOperation.extractNoCancellableResultData()
                self?.apply(answer: answer, for: sendMark, completingCheck: true)
            } catch {
                self?.apply(answer: .inconclusive, for: sendMark, completingCheck: true, error: error)
            }
        }

        applyOperation.addDependency(checkWrapper.targetOperation)

        let wrapper = checkWrapper.insertingTail(operation: applyOperation)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    func apply(catalogueResult result: Result<ExchangerAssetList, Error>) {
        mutex.lock()
        defer { mutex.unlock() }

        let catalogue: ExchangerAssetList?

        switch result {
        case let .success(list):
            catalogue = list
        case let .failure(error):
            logger.warning("Exchanger catalogue unavailable: \(error)")
            recordCooldown(for: error, intent: catalogueIntent)
            catalogue = nil
        }

        catalogueIntent = nil
        state.state = ExchangerAvailabilityState(
            region: state.state.region, catalogue: catalogue,
            isRefreshing: !pendingChecks.isEmpty, hasStarted: isStarted
        )
        scheduleRetryIfNeeded()
    }

    func loadCatalogue(intent: NovaAuthDemandIntent) {
        catalogueIntent = intent
        let loadWrapper = client.createAssetsWrapper(intent: intent)

        let applyOperation = ClosureOperation<Void> { [weak self] in
            self?.apply(catalogueResult: Result { try loadWrapper.targetOperation.extractNoCancellableResultData() })
        }

        applyOperation.addDependency(loadWrapper.targetOperation)

        let wrapper = loadWrapper.insertingTail(operation: applyOperation)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }
}

// MARK: Recovery

private extension ExchangerAvailability {
    enum Constants {
        static let retryDelays: [TimeInterval] = [2, 8, 30, 60]
    }

    func recordCooldown(for error: Error?, intent: NovaAuthDemandIntent?) {
        guard intent == retryIntent, case let .rateLimited(delay) = error as? ExchangerApiError, let delay else {
            return
        }

        retryNotBefore = max(retryNotBefore, timeProvider() + delay)
    }

    func cancelRetry() {
        retryScheduler?.cancel()
        retryScheduler = nil
    }

    func scheduleRetryIfNeeded() {
        let current = state.state
        guard !current.isRefreshing else { return }

        let check = pendingDemand.check && current.region == .none
        let catalogue = pendingDemand.catalogue && current.catalogue == nil
        pendingDemand = (false, false)
        guard current.region != .refused, current.region == .none || current.catalogue == nil else {
            cancelRetry()
            retryAttempt = 0
            retryNotBefore = 0
            return
        }

        guard isStarted, !isInBackground, hasObservers, retryScheduler == nil else { return }

        if check || catalogue {
            retryAttempt = 0
            startRefresh(check: check, catalogue: catalogue, intent: .userDriven)
            return
        }

        guard retryAttempt < Constants.retryDelays.count else { return }

        let delay = max(Constants.retryDelays[retryAttempt], retryNotBefore - timeProvider())
        let scheduler = Scheduler(with: self, callbackQueue: .global(qos: .utility))
        retryScheduler = scheduler
        scheduler.notifyAfter(delay)
    }
}

extension ExchangerAvailability: SchedulerDelegate {
    func didTrigger(scheduler: SchedulerProtocol) {
        mutex.lock()
        defer { mutex.unlock() }

        guard retryScheduler === scheduler else { return }

        retryScheduler = nil
        guard !isInBackground, hasObservers, state.state.region != .refused else { return }

        retryAttempt += 1
        refreshLocked(for: .retry)
    }
}

// MARK: ExchangerAvailabilityProtocol

extension ExchangerAvailability: ExchangerAvailabilityProtocol {
    func apply(
        answer: ExchangerRegionAnswer,
        for sendMark: ExchangerSendMark,
        completingCheck: Bool = false,
        error: Error? = nil
    ) {
        mutex.lock()
        defer {
            scheduleRetryIfNeeded()
            mutex.unlock()
        }

        let intent = pendingChecks.removeValue(forKey: ObjectIdentifier(sendMark))
        guard !completingCheck || intent != nil || answer == .refused else { return }

        let checkNumber = sendMark.requestNumber

        guard checkNumber > appliedCheck else {
            state.state.isRefreshing = !pendingChecks.isEmpty || catalogueIntent != nil
            return
        }

        if answer != .inconclusive {
            appliedCheck = checkNumber
        } else {
            recordCooldown(for: error, intent: intent)
        }

        let current = state.state

        let region: ExchangerRegionState = switch answer {
        case .available: .available
        case .refused: .refused
        case .inconclusive: current.region == .available ? .none : current.region
        }

        if region != current.region {
            logger.debug("Exchanger region: \(region)")
        }

        var catalogue = current.catalogue
        if region == .available, current.region != .available, let held = catalogue, timeProvider() >= held.freshUntil {
            catalogue = nil
            if !isInBackground, hasObservers, catalogueIntent == nil, let intent {
                loadCatalogue(intent: intent)
            }
        }

        state.state = ExchangerAvailabilityState(
            region: region, catalogue: catalogue,
            isRefreshing: !pendingChecks.isEmpty || catalogueIntent != nil, hasStarted: isStarted
        )
    }

    func refresh() {
        mutex.withLock {
            isStarted = true
            refreshLocked(for: .opening)
        }
    }

    func refreshIfNeeded() {
        mutex.withLock {
            isStarted = true
            refreshLocked(for: .picker)
        }
    }

    func refreshCatalogueIfStale() {
        mutex.withLock { refreshLocked(for: .catalogue) }
    }

    func refuseRegion(for sendMark: ExchangerSendMark) {
        apply(answer: .refused, for: sendMark)
    }

    func subscribe(
        _ target: AnyObject,
        notifyingIn queue: DispatchQueue,
        onChange: @escaping (ExchangerAvailabilityState) -> Void
    ) {
        mutex.lock()
        defer { mutex.unlock() }

        state.addObserver(with: target, sendStateOnSubscription: true, queue: queue) { _, newState in
            onChange(newState)
        }
        scheduleRetryIfNeeded()
    }

    func unsubscribe(_ target: AnyObject) {
        mutex.lock()
        defer { mutex.unlock() }

        state.removeObserver(by: target)
        if !hasObservers {
            pendingDemand = (false, false)
            cancelRetry()
        }
    }
}

// MARK: ApplicationHandlerDelegate

extension ExchangerAvailability: ApplicationHandlerDelegate {
    func didReceiveDidEnterBackground(notification _: Notification) {
        mutex.lock()
        defer { mutex.unlock() }

        isInBackground = true
        pendingDemand = (false, false)
        cancelRetry()
    }

    func didReceiveWillEnterForeground(notification _: Notification) {
        mutex.lock()
        defer { mutex.unlock() }

        isInBackground = false
        guard isStarted else { return }

        if hasObservers {
            refreshLocked(for: .foreground)
        } else {
            pendingChecks.removeAll()
            state.state = ExchangerAvailabilityState(
                region: state.state.region == .refused ? .refused : .none,
                catalogue: state.state.catalogue,
                isRefreshing: catalogueIntent != nil
            )
        }
    }
}
