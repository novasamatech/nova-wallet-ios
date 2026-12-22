import Foundation
import Operation_iOS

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
        timeProvider: @escaping () -> TimeInterval = MonotonicClock.now
    ) {
        self.priceIdsObservable = priceIdsObservable
        self.currency = currency
        self.repository = repository
        self.operationQueue = operationQueue
        self.logger = logger
        self.timeProvider = timeProvider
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

    func refreshIfStale() {
        queue.async { [weak self] in
            guard let self, !isFresh else { return }

            if cancellableStore.hasCall {
                hasPendingDemand = true
            } else {
                startRefresh()
            }
        }
    }
}

private extension CoingeckoStreamableSource {
    enum Constants {
        static let minimumRefreshInterval: TimeInterval = 60
    }

    var isFresh: Bool {
        guard let lastSuccessfulRequestStart else { return false }

        return timeProvider() - lastSuccessfulRequestStart < Constants.minimumRefreshInterval
    }

    func startRefresh() {
        guard !cancellableStore.hasCall else { return }
        guard !priceIds.isEmpty else {
            notify(.success(0))
            return
        }

        // always provide sorted to utilize the cache
        let sortedPrices = Array(priceIds).sorted()

        let requestStart = timeProvider()
        let fetchOperation = CoingeckoOperationFactory().fetchPriceOperation(
            for: sortedPrices,
            currency: currency
        )

        let saveOperation = repository.replaceOperation {
            try fetchOperation.extractNoCancellableResultData()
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
                let prices = try fetchOperation.extractNoCancellableResultData()
                lastSuccessfulRequestStart = requestStart
                notify(.success(prices.count))
            } catch {
                lastSuccessfulRequestStart = nil
                logger.warning("Failed to refresh prices: \(error)")
                notify(.failure(error))
            }

            let needsRefresh = hasPendingDemand && !isFresh
            hasPendingDemand = false

            if needsRefresh {
                startRefresh()
            }
        }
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
            hasPendingDemand = false
            startRefresh()
        }
    }
}
