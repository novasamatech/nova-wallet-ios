import UIKit
import UIKit_iOS
import Operation_iOS

final class TransactionHistoryInteractor: AnyCancellableCleaning, AnyProviderAutoCleaning {
    weak var presenter: TransactionHistoryInteractorOutputProtocol?

    let fetcherFactory: TransactionHistoryFetcherFactoryProtocol
    let chainRegistry: ChainRegistryProtocol
    let chainAsset: ChainAsset
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    let localFilterFactory: TransactionHistoryLocalFilterFactoryProtocol
    let poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol
    let poolOperationsMode: PoolOperationsHistoryModeProtocol
    let eventCenter: EventCenterProtocol
    let ahmInfoFactory: AHMFullInfoFactoryProtocol
    let metaAccount: MetaAccountModel
    let accountId: AccountId
    let pageSize: Int
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    private var fetcher: TransactionHistoryFetching?
    private var priceProvider: AnySingleValueProvider<PriceHistory>?

    private var localFilterCancellable: CancellableCall?
    private let poolOperationsCallStore = CancellableCallStore()

    private var currentFilter: WalletHistoryFilter = .all
    private var isHistoryRequested = false
    private var awaitsFirstPageOfRestart = false

    init(
        accountId: AccountId,
        chainAsset: ChainAsset,
        metaAccount: MetaAccountModel,
        fetcherFactory: TransactionHistoryFetcherFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        localFilterFactory: TransactionHistoryLocalFilterFactoryProtocol,
        poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol,
        poolOperationsMode: PoolOperationsHistoryModeProtocol,
        eventCenter: EventCenterProtocol,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        currencyManager: CurrencyManagerProtocol,
        ahmInfoFactory: AHMFullInfoFactoryProtocol,
        operationQueue: OperationQueue,
        pageSize: Int,
        logger: LoggerProtocol
    ) {
        self.accountId = accountId
        self.chainAsset = chainAsset
        self.fetcherFactory = fetcherFactory
        self.chainRegistry = chainRegistry
        self.localFilterFactory = localFilterFactory
        self.poolsRuntimeFactory = poolsRuntimeFactory
        self.poolOperationsMode = poolOperationsMode
        self.eventCenter = eventCenter
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.pageSize = pageSize
        self.metaAccount = metaAccount
        self.ahmInfoFactory = ahmInfoFactory
        self.operationQueue = operationQueue
        self.logger = logger
        self.currencyManager = currencyManager
    }

    deinit {
        clear(cancellable: &localFilterCancellable)
        poolOperationsCallStore.cancel()
    }
}

// MARK: - Private

private extension TransactionHistoryInteractor {
    func setupFetcher(for filter: WalletHistoryFilter) {
        do {
            fetcher = try fetcherFactory.createFetcher(
                for: accountId,
                chainAsset: chainAsset,
                pageSize: pageSize,
                filter: filter
            )

            fetcher?.delegate = self

            fetcher?.start()
            presenter?.didReceiveFetchingState(isComplete: false)
        } catch {
            presenter?.didReceive(error: .setupFailed(error))
        }
    }

    func setupPriceHistorySubscription() {
        guard let priceId = chainAsset.asset.priceId else {
            priceProvider = nil
            return
        }

        clear(singleValueProvider: &priceProvider)

        priceProvider = subscribeToPriceHistory(for: priceId, currency: selectedCurrency)
    }

    func provideLocalFilter() {
        clear(cancellable: &localFilterCancellable)

        let wrapper = localFilterFactory.createWrapper()

        wrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard self?.localFilterCancellable === wrapper else {
                    return
                }

                self?.localFilterCancellable = nil

                do {
                    let localFilter = try wrapper.targetOperation.extractNoCancellableResultData()
                    self?.presenter?.didReceive(localFilter: localFilter)
                } catch {
                    self?.presenter?.didReceive(error: .localFilter(error))
                }
            }
        }

        localFilterCancellable = wrapper

        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    // Asks the runtime whether the network has pools. The answer does not wait for a runtime that is not
    // built yet, so the first request of the history is only a few local operations away.
    func resolvePoolOperations() {
        poolOperationsCallStore.cancel()

        let wrapper = poolsRuntimeFactory.createPoolsCodingFactoryWrapper(for: chainAsset)

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: poolOperationsCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(poolsCodingFactory):
                self?.apply(networkHasPools: poolsCodingFactory != nil)
            case let .failure(error):
                // the decision stays as it is, and the history is not held back by this question
                self?.logger.error("Can't tell whether the network has pools: \(error)")
                self?.requestHistoryIfNeeded()
            }
        }
    }

    func apply(networkHasPools: Bool) {
        let isRequestChanged = poolOperationsMode.apply(networkHasPools: networkHasPools)

        guard isHistoryRequested else {
            requestHistoryIfNeeded()
            return
        }

        if isRequestChanged {
            // From the first page again, once per change of the answer and with the filter of the user.
            // What is in the list stays there until the first page of the new request arrives.
            awaitsFirstPageOfRestart = true
            presenter?.didReceiveHistoryRestart()
            setupFetcher(for: currentFilter)
        }

        // also after a runtime upgrade that changed nothing here: the pool accounts come from the runtime
        provideLocalFilter()
    }

    // Operations kept in the storage are shown before the source answers. A pool operation among them tells
    // that the stored first page was requested with pool operations: a first page requested without them
    // removes every stored operation it does not contain, except the ones identified by their extrinsic
    // hash, as those sent from this app are. That holds after the history was requested again too: a
    // request that was replaced cannot write once it is stopped (`TransactionHistorySyncService`), and what
    // it wrote before is what the fetcher of the new request reads.
    func hasStoredPoolOperations(in changes: [DataProviderChange<TransactionHistoryItem>]) -> Bool {
        changes.contains { change in
            guard let item = change.item else {
                return false
            }

            return [CallCodingPath.poolReward, .poolSlash].contains(item.callPath) && !item.isIdentifierMatchesLocal
        }
    }

    func requestHistoryIfNeeded() {
        guard !isHistoryRequested else {
            return
        }

        isHistoryRequested = true

        provideLocalFilter()
        setupFetcher(for: currentFilter)
    }

    func checkIfHasRelayChainAccount(relayChainId: ChainModel.Id) -> Bool {
        guard let chain = chainRegistry.getChain(for: relayChainId) else {
            return false
        }

        let chainAccountRequest = chain.accountRequest()

        return metaAccount.fetch(for: chainAccountRequest) != nil
    }

    func provideAHMInfo() {
        guard
            let parentChainId = chainAsset.chain.parentId,
            checkIfHasRelayChainAccount(relayChainId: parentChainId)
        else {
            return
        }

        let wrapper = ahmInfoFactory.fetch(by: parentChainId)

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(fullInfo):
                guard
                    let fullInfo,
                    fullInfo.destinationChain.chainId == self?.chainAsset.chain.chainId
                else { return }

                self?.presenter?.didReceive(ahmFullInfo: fullInfo)
            case let .failure(error):
                self?.presenter?.didReceive(error: .fetchFailed(error))
            }
        }
    }
}

// MARK: - TransactionHistoryInteractorInputProtocol

extension TransactionHistoryInteractor: TransactionHistoryInteractorInputProtocol {
    func loadNext() {
        guard let fetcher = fetcher, !fetcher.isFetching, !fetcher.isComplete else {
            presenter?.didReceive(changes: [])
            return
        }

        fetcher.fetchNext()
    }

    func setup() {
        // the observer is kept weakly by the event center, so it needs no removal when the screen goes away
        eventCenter.add(observer: self, dispatchIn: .main)

        provideAHMInfo()
        setupPriceHistorySubscription()
        resolvePoolOperations()
    }

    func remakeSubscriptions() {
        setupPriceHistorySubscription()
    }

    func retryLocalFilter() {
        provideLocalFilter()
    }

    func set(filter: WalletHistoryFilter) {
        currentFilter = filter

        // the list is filled anew for the filter, so it also decides anew what it hides
        poolOperationsMode.startList(for: filter)
        awaitsFirstPageOfRestart = false

        // the first request has not started yet and will take this filter
        guard isHistoryRequested else {
            return
        }

        setupFetcher(for: filter)
    }
}

// MARK: - PriceLocalStorageSubscriber

extension TransactionHistoryInteractor: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    func handlePriceHistory(
        result: Result<PriceHistory?, Error>,
        priceId _: AssetModel.PriceId
    ) {
        switch result {
        case let .success(optHistory):
            if let history = optHistory {
                let calculator = TokenPriceCalculator(history: history)
                presenter?.didReceive(priceCalculator: calculator)
            }

        case let .failure(error):
            presenter?.didReceive(error: .priceFailed(error))
        }
    }
}

// MARK: - TransactionHistoryFetcherDelegate

extension TransactionHistoryInteractor: TransactionHistoryFetcherDelegate {
    func didReceiveHistoryChanges(
        _: TransactionHistoryFetching,
        changes: [DataProviderChange<TransactionHistoryItem>],
        origin: TransactionHistoryChangesOrigin
    ) {
        let mayHavePoolOperations: Bool

        switch origin {
        case .source:
            // The answer of the source. Whether the source was asked for pool rewards is up to the mode:
            // every change of that replaces the fetcher, so a page is of the current kind.
            mayHavePoolOperations = true
        case .storage:
            // the storage tells nothing about the current request, only what an earlier one left in it
            mayHavePoolOperations = hasStoredPoolOperations(in: changes)
        }

        // The rewards that stand for the transfers of pool accounts come with these changes, so the mode
        // is switched before they are handed over: the list draws them once, with the transfers hidden.
        let isHidingChanged = mayHavePoolOperations && poolOperationsMode.confirmPoolOperationsShown()

        presenter?.didReceive(changes: changes)

        if origin == .source, awaitsFirstPageOfRestart {
            awaitsFirstPageOfRestart = false
            presenter?.didReceiveFirstPageOfRestartedHistory()
        }

        // an empty page changes nothing in the list, so nothing makes it apply its filters again
        if isHidingChanged, changes.isEmpty {
            provideLocalFilter()
        }
    }

    func didReceiveHistoryError(_: TransactionHistoryFetching, error: TransactionHistoryFetcherError) {
        presenter?.didReceive(error: .fetchFailed(error))
    }

    func didUpdateFetchingState() {
        guard let fetcher = fetcher else { return }
        presenter?.didReceiveFetchingState(isComplete: !fetcher.isFetching)
    }
}

// MARK: - EventVisitorProtocol

extension TransactionHistoryInteractor: EventVisitorProtocol {
    // The runtime of the token's network got known or was upgraded. If that is when the network turns out to
    // have pools, the history is requested again with pool operations; in any case the filters are built
    // again, and the presenter applies them to every operation it already has.
    func processRuntimeCoderReady(event: RuntimeCoderCreated) {
        guard event.chainId == chainAsset.chain.chainId else {
            return
        }

        resolvePoolOperations()
    }
}

// MARK: - SelectedCurrencyDepending

extension TransactionHistoryInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        if presenter != nil {
            setupPriceHistorySubscription()
        }
    }
}
