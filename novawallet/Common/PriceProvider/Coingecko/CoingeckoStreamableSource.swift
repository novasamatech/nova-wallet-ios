import Foundation
import Foundation_iOS
import Operation_iOS
import SubstrateSdk

final class CoingeckoStreamableSource: StreamableSourceProtocol {
    typealias Model = PriceData

    private let cancellableStore = CancellableCallStore()
    private let priceIdsObservable: Observable<Set<AssetModel.PriceId>>
    private var priceIds: Set<AssetModel.PriceId> = []
    private var lastSuccessfulRequestStart: TimeInterval?
    private var hasPendingDemand = false
    private var completions: [(Result<Int, Error>) -> Void] = []
    private let timeProvider: () -> TimeInterval
    private let logger: LoggerProtocol
    private let operationFactory: CoingeckoOperationFactoryProtocol
    private let retryStrategy: ReconnectionStrategyProtocol
    private let applicationHandler: ApplicationHandlerProtocol
    private var isApplicationActive: Bool
    private var wasBackgrounded = false
    private var retryScheduler: Scheduler?
    private var retryDeadline: TimeInterval?
    private var retryAttempt = 0
    private var retriesEnabled: Bool
    private let providers = NSHashTable<StreamableProvider<PriceData>>.weakObjects()
    private var demand: [ObjectIdentifier: (owner: WeakWrapper, ids: Set<AssetModel.PriceId>)] = [:]
    private var pricedIdentifiers = Set<String>()

    private let queue = DispatchQueue(
        label: "io.novasama.coingeckostreamablesource.queue.\(UUID().uuidString)",
        qos: .utility
    )

    let currency: Currency
    let repository: AnyDataProviderRepository<PriceData>
    let operationQueue: OperationQueue

    init(
        priceIdsObservable: Observable<Set<AssetModel.PriceId>>,
        currency: Currency,
        repository: AnyDataProviderRepository<PriceData>,
        operationQueue: OperationQueue,
        logger: LoggerProtocol,
        currencyManager: CurrencyManagerProtocol? = nil,
        operationFactory: CoingeckoOperationFactoryProtocol = CoingeckoOperationFactory(),
        retryStrategy: ReconnectionStrategyProtocol = ExponentialReconnection(multiplier: 8),
        timeProvider: @escaping () -> TimeInterval = MonotonicClock.now,
        applicationHandler: ApplicationHandlerProtocol = ApplicationHandler(),
        isApplicationActive: Bool = true
    ) {
        self.priceIdsObservable = priceIdsObservable
        self.currency = currency
        self.repository = repository
        self.operationQueue = operationQueue
        self.logger = logger
        self.operationFactory = operationFactory
        self.retryStrategy = retryStrategy
        self.timeProvider = timeProvider
        self.applicationHandler = applicationHandler
        self.isApplicationActive = isApplicationActive
        retriesEnabled = currencyManager.map { $0.selectedCurrency.id == currency.id } ?? true
        applicationHandler.delegate = self
        currencyManager?.addObserver(with: self, queue: queue) { [weak self] _, selectedCurrency in
            guard let self else { return }

            retriesEnabled = selectedCurrency.id == currency.id

            if retriesEnabled, self.isApplicationActive {
                if !isFresh || !missingPriceIds.isEmpty {
                    startRefresh()
                }
            } else {
                cancelRetry()
                hasPendingDemand = retriesEnabled
            }
        }
        subscribe()
    }

    deinit {
        cancellableStore.cancel()
    }

    func fetchHistory(runningIn queue: DispatchQueue?, commitNotificationBlock: ((Result<Int, Error>?) -> Void)?) {
        guard let closure = commitNotificationBlock else {
            return
        }

        let result: Result<Int, Error> = Result.success(0)

        if let queue {
            queue.async {
                closure(result)
            }
        } else {
            closure(result)
        }
    }

    func refresh(
        runningIn queue: DispatchQueue?,
        commitNotificationBlock: ((Result<Int, Error>?) -> Void)?
    ) {
        self.queue.async { [weak self] in
            guard let self else { return }

            if let commitNotificationBlock {
                completions.append { result in
                    dispatchInQueueWhenPossible(queue) {
                        commitNotificationBlock(result)
                    }
                }
            }

            startRefresh()
        }
    }

    func track(provider: StreamableProvider<PriceData>) {
        queue.async { [weak self, weak provider] in
            guard let self, let provider else { return }

            providers.add(provider)
            scheduleRetry()
        }
    }

    func updateDemand(_ ids: Set<AssetModel.PriceId>, owner: AnyObject) {
        queue.async { [weak self, weak owner] in
            guard let self, let owner else { return }

            let key = ObjectIdentifier(owner)
            demand = demand.filter { $0.value.owner.target != nil }
            guard demand[key]?.ids != ids else { return }

            let previous = missingPriceIds
            demand[key] = (WeakWrapper(target: owner), ids)

            if retryDeadline == nil, !cancellableStore.hasCall, !missingPriceIds.isSubset(of: previous) {
                retryAttempt = min(retryAttempt, Constants.maximumRetries - 1)
            }

            guard needsRetry else {
                cancelRetry(keepDeadline: !isApplicationActive)
                return
            }

            scheduleRetry()
        }
    }

    func refreshIfStale() {
        queue.async { [weak self] in
            guard let self, !isFresh else { return }

            if cancellableStore.hasCall || !isApplicationActive {
                hasPendingDemand = retryDeadline == nil
            } else if retriesEnabled, retryScheduler == nil || lastSuccessfulRequestStart != nil {
                startRefresh()
            }
        }
    }
}

private extension CoingeckoStreamableSource {
    enum Constants {
        static let minimumRefreshInterval: TimeInterval = 60
        static let maximumRetries = 2
    }

    var isFresh: Bool {
        guard let lastSuccessfulRequestStart else { return false }

        return timeProvider() - lastSuccessfulRequestStart < Constants.minimumRefreshInterval
    }

    var requiredPriceIds: Set<AssetModel.PriceId> {
        demand.values.reduce(into: Set<AssetModel.PriceId>()) { result, item in
            if item.owner.target != nil {
                result.formUnion(item.ids)
            }
        }.intersection(priceIds)
    }

    var missingPriceIds: Set<AssetModel.PriceId> {
        requiredPriceIds.filter {
            !pricedIdentifiers.contains(PriceData.createIdentifier(for: $0, currencyId: currency.id))
        }
    }

    var needsRetry: Bool {
        guard retriesEnabled, !priceIds.isEmpty else { return false }
        guard lastSuccessfulRequestStart == nil else { return !missingPriceIds.isEmpty }

        return !requiredPriceIds.isEmpty || (retryAttempt < Constants.maximumRetries && providers.anyObject != nil)
    }

    var nextRetryAttempt: Int {
        min(retryAttempt + 1, Constants.maximumRetries)
    }

    func cancelRetry(keepDeadline: Bool = false) {
        retryScheduler?.cancel()
        retryScheduler = nil
        if !keepDeadline {
            retryDeadline = nil
        }
    }

    func startRefresh(isRetry: Bool = false) {
        guard !cancellableStore.hasCall else { return }

        cancelRetry()

        guard !priceIds.isEmpty else {
            notify(.success(0))
            return
        }

        if isRetry {
            retryAttempt = nextRetryAttempt
        } else {
            retryAttempt = 0
            pricedIdentifiers.removeAll()
        }

        refreshPrices()
    }

    func refreshPrices() {
        // always provide sorted to utilize the cache
        let sortedPrices = Array(priceIds).sorted()

        let requestStart = timeProvider()
        let fetchOperation = operationFactory.fetchPriceOperation(
            for: sortedPrices,
            currency: currency
        )

        let saveOperation = repository.replaceOperation {
            let prices = try fetchOperation.extractNoCancellableResultData()
            guard prices.contains(where: \.hasPositiveRate) else {
                throw NetworkBaseError.unexpectedEmptyData
            }

            return prices
        }

        saveOperation.addDependency(fetchOperation)

        let wrapper = CompoundOperationWrapper(
            targetOperation: saveOperation,
            dependencies: [fetchOperation]
        )

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: cancellableStore,
            runningCallbackIn: queue
        ) { [weak self] result in
            guard let self else { return }

            do {
                try result.get()
                if pricedIdentifiers.isEmpty {
                    retryAttempt = 0
                }
                let prices = try fetchOperation.extractNoCancellableResultData()
                pricedIdentifiers = Set(prices.lazy.filter(\.hasPositiveRate).map(\.identifier))
                lastSuccessfulRequestStart = requestStart
                notify(.success(prices.count))
            } catch {
                lastSuccessfulRequestStart = nil
                logger.warning("Failed to refresh prices: \(error)")
                notify(.failure(error))
            }

            let needsRefresh = hasPendingDemand && lastSuccessfulRequestStart != nil && !isFresh
            hasPendingDemand = false

            if needsRefresh, isApplicationActive, retriesEnabled {
                startRefresh()
            } else {
                scheduleRetry(afterRequest: true)
            }
        }
    }

    func scheduleRetry(afterRequest: Bool = false) {
        // A failed endpoint can recover at any time. A partial batch can omit unsupported tokens forever.
        guard
            isApplicationActive || afterRequest,
            needsRetry, retryScheduler == nil, !cancellableStore.hasCall,
            lastSuccessfulRequestStart == nil || retryAttempt < Constants.maximumRetries,
            let interval = retryStrategy.reconnectAfter(attempt: nextRetryAttempt) else {
            return
        }

        let now = timeProvider()
        let deadline = retryDeadline ?? now + interval
        retryDeadline = deadline
        guard isApplicationActive else { return }

        let delay = max(0, deadline - now)
        let scheduler = Scheduler(with: self, callbackQueue: queue)
        retryScheduler = scheduler
        scheduler.notifyAfter(delay)
    }

    func notify(_ result: Result<Int, Error>) {
        let callbacks = completions
        completions = []
        callbacks.forEach { $0(result) }
    }

    func subscribe() {
        priceIdsObservable.addObserver(
            with: self,
            sendStateOnSubscription: true,
            queue: queue
        ) { [weak self] _, newState in
            guard let self, priceIds != newState else { return }

            cancellableStore.cancel()
            priceIds = newState
            lastSuccessfulRequestStart = nil
            hasPendingDemand = retriesEnabled && !isApplicationActive
            guard retriesEnabled, isApplicationActive else {
                cancelRetry()
                notify(.success(0))
                return
            }

            startRefresh()
        }
    }
}

extension CoingeckoStreamableSource: SchedulerDelegate {
    func didTrigger(scheduler: SchedulerProtocol) {
        guard scheduler === retryScheduler else { return }

        retryScheduler = nil
        retryDeadline = nil
        if isApplicationActive, needsRetry {
            startRefresh(isRetry: true)
        }
    }
}

extension CoingeckoStreamableSource: ApplicationHandlerDelegate {
    func didReceiveWillResignActive(notification _: Notification) {
        queue.async { [weak self] in
            guard let self else { return }

            isApplicationActive = false
            hasPendingDemand = false
            cancelRetry(keepDeadline: true)
        }
    }

    func didReceiveDidEnterBackground(notification _: Notification) {
        queue.async { [weak self] in
            self?.wasBackgrounded = true
        }
    }

    func didReceiveDidBecomeActive(notification _: Notification) {
        queue.async { [weak self] in
            guard let self, !isApplicationActive else { return }

            isApplicationActive = true
            let foregroundDemand = wasBackgrounded && (!requiredPriceIds.isEmpty || providers.anyObject != nil)
            wasBackgrounded = false

            if retriesEnabled, !isFresh, hasPendingDemand || foregroundDemand {
                hasPendingDemand = cancellableStore.hasCall
                startRefresh()
            } else {
                scheduleRetry()
            }
        }
    }
}
