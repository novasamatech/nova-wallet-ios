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

    private var fetcher: TransactionHistoryFetching?
    private var priceProvider: AnySingleValueProvider<PriceHistory>?

    private var localFilterCancellable: CancellableCall?
    private let poolOperationsCallStore = CancellableCallStore()

    private var currentFilter: WalletHistoryFilter = .all
    private var isHistoryRequested = false
    private var isHistoryRequestedAgain = false
    private var shownOperations = TransactionHistoryShownOperations()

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
        pageSize: Int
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
            case .failure:
                // the decision stays as it is, and the history is not held back by this question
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
            // From the first page again, once per change of the answer. What is on the screen stays there,
            // with the transfers of pool accounts listed, until the first page of the new request arrives.
            isHistoryRequestedAgain = true
            shownOperations.startNewRequest()
            setupFetcher(for: currentFilter)
        }

        // also after a runtime upgrade that changed nothing here: the pool accounts come from the runtime
        provideLocalFilter()
    }

    // Operations stored by an earlier opening of the history are shown before the source answers. A pool
    // operation among them tells that they were requested with pool operations: a first page requested
    // without them removes every stored operation it does not contain, except the ones identified by their
    // extrinsic hash, as those sent from this app are. That holds until this screen requests the history
    // again: from then on a request of its own may still be writing to the storage.
    func hasStoredPoolOperations(in changes: [DataProviderChange<TransactionHistoryItem>]) -> Bool {
        guard !isHistoryRequestedAgain else {
            return false
        }

        return changes.contains { change in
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

        // the presenter has emptied its list for the new filter
        shownOperations.reset()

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
        _ source: TransactionHistoryFetching,
        changes: [DataProviderChange<TransactionHistoryItem>]
    ) {
        let isRequestedPage = source === fetcher

        shownOperations.apply(changes: changes)

        // the pages of a previous request leave the list together with the first page of the new one
        let leftovers = isRequestedPage ? shownOperations.finishNewRequest() : []

        presenter?.didReceive(changes: changes + leftovers.map { .delete(deletedIdentifier: $0) })

        // Transfers of pool accounts may be hidden from now on: the rewards that stand for them have just
        // been handed over. The mode has switched already, building the filters again makes the list
        // apply it.
        if
            isRequestedPage || hasStoredPoolOperations(in: changes),
            poolOperationsMode.confirmPoolOperationsShown() {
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
