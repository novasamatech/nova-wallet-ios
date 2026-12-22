import UIKit
import Operation_iOS
import BigInt
import SubstrateSdk

final class SwapSetupInteractor: SwapBaseInteractor {
    let flowState: SwapTokensFlowStateProtocol
    let storageRepository: AnyDataProviderRepository<ChainStorageItem>
    let chartSession: SwapPriceChartSession
    let assetListObservable: AssetListModelObservable
    let refreshPrices: (Currency) -> Void
    let historyItemsObserver: SwapHistoryItemsObserving

    private var canPayFeeInAssetCall = CancellableCallStore()
    private let maxFeeEstimateCall = CancellableCallStore()

    private var accountInfoRemoteSubscriptions: [ChainModel.Id: CallbackBatchRawStorageSubscription] = [:]

    private var requoteChange = Debouncer(delay: 4)

    private var hadExchangerEdges = false
    private var lastOnChainRecoveryId: UUID?
    private lazy var payAccountCheck = SwapPayAccountRouteCheck(
        state: flowState, operationQueue: operationQueue, logger: logger
    )

    weak var presenter: SwapSetupInteractorOutputProtocol? {
        basePresenter as? SwapSetupInteractorOutputProtocol
    }

    private var receiveChainAsset: ChainAsset? {
        didSet {
            clearSubscriptionsByAssets(activeChainAssets)
        }
    }

    private var payChainAsset: ChainAsset? {
        didSet {
            clearSubscriptionsByAssets(activeChainAssets)
        }
    }

    private var feeChainAsset: ChainAsset? {
        didSet {
            clearSubscriptionsByAssets(activeChainAssets)
        }
    }

    private var activeChainAssets: Set<ChainAssetId> {
        Set(
            [
                receiveChainAsset?.chainAssetId,
                payChainAsset?.chainAssetId,
                feeChainAsset?.chainAssetId,
                feeChainAsset?.chain.utilityChainAssetId()
            ].compactMap { $0 }
        )
    }

    init(
        state: SwapTokensFlowStateProtocol,
        chainRegistry: ChainRegistryProtocol,
        assetStorageFactory: AssetStorageInfoOperationFactoryProtocol,
        walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol,
        storageRepository: AnyDataProviderRepository<ChainStorageItem>,
        chartSession: SwapPriceChartSession,
        historyItemsObserver: SwapHistoryItemsObserving,
        currencyManager: CurrencyManagerProtocol,
        refreshPrices: @escaping (Currency) -> Void,
        selectedWallet: MetaAccountModel,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        flowState = state
        self.refreshPrices = refreshPrices
        self.storageRepository = storageRepository
        self.chartSession = chartSession
        self.historyItemsObserver = historyItemsObserver
        assetListObservable = state.assetListObservable

        super.init(
            state: state,
            chainRegistry: chainRegistry,
            assetStorageFactory: assetStorageFactory,
            walletLocalSubscriptionFactory: walletLocalSubscriptionFactory,
            currencyManager: currencyManager,
            selectedWallet: selectedWallet,
            operationQueue: operationQueue,
            logger: logger,
            quoteDebounceDelay: 0.3
        )
    }

    deinit {
        canPayFeeInAssetCall.cancel()
        maxFeeEstimateCall.cancel()
        clearDestRemoteSubscription()
        clearOriginRemoteSubscription()
        requoteChange.cancel()
        flowState.exchangerAvailability.unsubscribe(self)
        historyItemsObserver.stop()
    }

    private func provideCanPayFee(for asset: ChainAsset) {
        canPayFeeInAssetCall.cancel()

        // we currently don't allow to pay for swaps in non native token for proxy
        guard selectedWallet.type != .proxied else {
            presenter?.didReceiveCanPayFeeInPayAsset(false, chainAssetId: asset.chainAssetId)
            return
        }

        let wrapper = assetsExchangeService.canPayFee(in: asset)

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: canPayFeeInAssetCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(isFeeSupported):
                self?.presenter?.didReceiveCanPayFeeInPayAsset(
                    isFeeSupported,
                    chainAssetId: asset.chainAssetId
                )
            case let .failure(error):
                self?.logger.error("Unexpected error: \(error)")
                self?.presenter?.didReceiveCanPayFeeInPayAsset(false, chainAssetId: asset.chainAssetId)
            }
        }
    }

    private func clearOriginRemoteSubscription() {
        if let chainId = payChainAsset?.chain.chainId, chainId != receiveChainAsset?.chain.chainId {
            accountInfoRemoteSubscriptions[chainId]?.unsubscribe()
            accountInfoRemoteSubscriptions[chainId] = nil
        }
    }

    private func clearDestRemoteSubscription() {
        if let chainId = receiveChainAsset?.chain.chainId, chainId != payChainAsset?.chain.chainId {
            accountInfoRemoteSubscriptions[chainId]?.unsubscribe()
            accountInfoRemoteSubscriptions[chainId] = nil
        }
    }

    private func setupRemoteSubscription(for chain: ChainModel) {
        guard
            accountInfoRemoteSubscriptions[chain.chainId] == nil,
            let accountId = selectedWallet.fetch(for: chain.accountRequest())?.accountId,
            let connection = chainRegistry.getConnection(for: chain.chainId),
            let runtimeService = chainRegistry.getRuntimeProvider(for: chain.chainId) else {
            return
        }

        do {
            logger.debug("Subscribing to account info remotely for chain \(chain.name)")

            let localKeyFactory = LocalStorageKeyFactory()

            let accountInfoKey = try localKeyFactory.createFromStoragePath(
                SystemPallet.accountPath,
                accountId: accountId,
                chainId: chain.chainId
            )

            let accountInfoRequest = BatchStorageSubscriptionRequest(
                innerRequest: MapSubscriptionRequest(
                    storagePath: SystemPallet.accountPath,
                    localKey: accountInfoKey,
                    keyParamClosure: {
                        BytesCodable(wrappedValue: accountId)
                    }
                ),
                mappingKey: nil
            )

            let remoteSubscription = CallbackBatchRawStorageSubscription(
                requests: [accountInfoRequest],
                connection: connection,
                runtimeService: runtimeService,
                repository: storageRepository,
                operationQueue: operationQueue,
                callbackQueue: .main,
                callbackClosure: { _ in
                    // we are listening remote subscription via database
                }
            )

            accountInfoRemoteSubscriptions[chain.chainId] = remoteSubscription

            remoteSubscription.subscribe()
        } catch {
            logger.error("Unexpected error: \(error)")
        }
    }

    override func setupReQuoteSubscription(for _: ChainAssetId, assetOut _: ChainAssetId) {
        requoteChange.cancel()

        assetsExchangeService.subscribeRequoteService(
            for: self,
            ignoreIfAlreadyAdded: true,
            notifyingIn: .main
        ) { [weak self] in
            self?.requoteChange.debounce {
                self?.presenter?.didReceiveQuoteDataChanged()
            }
        }
    }

    override func performUpdateOnGraphChange() {
        if let payChainAsset {
            provideCanPayFee(for: payChainAsset)
        }

        let hasExchangerEdges = flowState.hasExchangerEdges
        if hasExchangerEdges != hadExchangerEdges {
            hadExchangerEdges = hasExchangerEdges
            // The queued request will already see the recovered graph at dispatch.
            if !hasExchangerEdges || pendingQuoteScope != .automatic {
                presenter?.didChangeExchangerRoutes(available: hasExchangerEdges)
            }
        }

        if let recoveryId = flowState.onChainRecoveryId, recoveryId != lastOnChainRecoveryId {
            lastOnChainRecoveryId = recoveryId
            if pendingQuoteScope == nil {
                presenter?.didRecoverOnChainRoutes()
            }
        }

        payAccountCheck.refresh()
    }

    private func provideChangedPrices(from oldModel: AssetListModel, to newModel: AssetListModel) {
        let oldPrices = (try? oldModel.priceResult?.get()) ?? [:]
        let newPrices = (try? newModel.priceResult?.get()) ?? [:]

        let changedPriceIds = [payChainAsset, receiveChainAsset, feeChainAsset].reduce(
            into: [AssetModel.PriceId: ChainAssetId]()
        ) { accum, chainAsset in
            guard
                let chainAsset,
                let priceId = chainAsset.asset.priceId,
                oldPrices[chainAsset.chainAssetId] != newPrices[chainAsset.chainAssetId] else {
                return
            }

            accum[priceId] = chainAsset.chainAssetId
        }

        changedPriceIds.forEach { priceId, chainAssetId in
            presenter?.didReceive(price: newPrices[chainAssetId], priceId: priceId)
        }
    }

    override func applyCurrency() {
        presenter?.didReceive(selectedCurrency: selectedCurrency)
    }

    override func setup() {
        super.setup()

        hadExchangerEdges = flowState.hasExchangerEdges
        lastOnChainRecoveryId = flowState.onChainRecoveryId
        flowState.exchangerAvailability.refresh()

        assetListObservable.addObserver(with: self, queue: .main) { [weak self] oldState, newState in
            self?.provideChangedPrices(from: oldState.value, to: newState.value)
        }

        flowState.exchangerAvailability.subscribe(self, notifyingIn: .main) { [weak self] state in
            guard let self else {
                return
            }

            payAccountCheck.availability = state
            presenter?.didReceive(exchangerRefusal: ExchangerRegionRefusal(state: state, chainRegistry: chainRegistry))
        }

        historyItemsObserver.start(for: selectedWallet.metaId) { [weak self] items in
            let now = Date()
            let hasRunningExchange = items.values.contains { $0.isRunningExchange(at: now) }
            self?.presenter?.didReceiveSwapHistory(hasRunningExchange: hasRunningExchange)
        }
    }
}

extension SwapSetupInteractor: SwapSetupInteractorInputProtocol {
    func refreshPricesIfStale() {
        refreshPrices(selectedCurrency)
    }

    func checkAddedPayAccount(onUnsupported: @escaping () -> Void) {
        guard let payChainAsset, let receiveChainAsset else { return }

        payAccountCheck.start(
            pay: payChainAsset.chainAssetId,
            receive: receiveChainAsset.chainAssetId,
            onUnsupported: onUnsupported
        )
    }

    func cancelPayAccountCheck() {
        payAccountCheck.cancel()
    }

    func update(receiveChainAsset: ChainAsset?) {
        guard self.receiveChainAsset?.chainAssetId != receiveChainAsset?.chainAssetId else {
            return
        }

        clearDestRemoteSubscription()

        self.receiveChainAsset = receiveChainAsset

        if let receiveChainAsset {
            setupRemoteSubscription(for: receiveChainAsset.chain)

            setReceiveChainAssetSubscriptions(receiveChainAsset)
        }

        assetsExchangeService.throttleRequoteService()
    }

    func update(payChainAsset: ChainAsset?) {
        guard self.payChainAsset?.chainAssetId != payChainAsset?.chainAssetId else {
            return
        }

        clearOriginRemoteSubscription()

        self.payChainAsset = payChainAsset

        if let payChainAsset = payChainAsset {
            setupRemoteSubscription(for: payChainAsset.chain)

            setPayChainAssetSubscriptions(payChainAsset)
            provideCanPayFee(for: payChainAsset)
        }

        assetsExchangeService.throttleRequoteService()
    }

    func update(feeChainAsset: ChainAsset?) {
        self.feeChainAsset = feeChainAsset
        feeChainAsset.map {
            setFeeChainAssetSubscriptions($0)
        }
    }

    func estimateMaxFee(for quoteArgs: AssetConversion.QuoteArgs, slippage: BigRational, feeAsset: ChainAsset) {
        maxFeeEstimateCall.cancel()

        let quoteWrapper = assetsExchangeService.fetchQuoteWrapper(for: quoteArgs, scope: .automatic)

        let feeWrapper = OperationCombiningService<AssetExchangeFee>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [assetsExchangeService] in
            let quote = try quoteWrapper.targetOperation.extractNoCancellableResultData()

            let feeArgs = AssetExchangeFeeArgs(
                route: quote.route,
                slippage: slippage,
                feeAssetId: feeAsset.chainAssetId
            )

            return assetsExchangeService.estimateFee(for: feeArgs)
        }

        feeWrapper.addDependency(wrapper: quoteWrapper)

        executeCancellable(
            wrapper: feeWrapper.insertingHead(operations: quoteWrapper.allOperations),
            inOperationQueue: operationQueue,
            backingCallIn: maxFeeEstimateCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            self?.assetsExchangeService.throttleRequoteService()

            switch result {
            case let .success(fee):
                self?.presenter?.didReceive(maxFeeEstimate: fee, for: quoteArgs)
            case let .failure(error):
                self?.logger.warning("Max fee estimate failed: \(error)")
            }
        }
    }

    func cancelMaxFeeEstimate() {
        maxFeeEstimateCall.cancel()
    }

    func saveChartPeriod(_ period: PriceHistoryPeriod) {
        chartSession.selectedPeriod = period
    }
}
