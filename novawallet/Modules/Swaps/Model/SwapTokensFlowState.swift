import Foundation
import Operation_iOS

protocol SwapTokensFlowStateProtocol {
    var assetListObservable: AssetListModelObservable { get }

    var priceStore: AssetExchangePriceStoring { get }

    var generalLocalSubscriptionFactory: GeneralStorageSubscriptionFactoryProtocol { get }

    var exchangerAvailability: ExchangerAvailabilityProtocol { get }

    var hasExchangerEdges: Bool { get }
    var onChainRecoveryId: UUID? { get }

    func fundingRouteWrapper(
        from origin: ChainAssetId?,
        to destination: ChainAssetId,
        availability: ExchangerAvailabilityState
    ) -> CompoundOperationWrapper<Bool?>
    func updateWallet(_ wallet: MetaAccountModel)
    func subscribeAssetExchangeService(
        for target: AnyObject,
        onChange: @escaping (AssetsExchangeServiceProtocol) -> Void
    )

    func setupAssetExchangeService() -> AssetsExchangeServiceProtocol
    func setupWalletDelayedCallExecProvider() -> WalletDelayedExecutionProviding
}

extension SwapTokensFlowStateProtocol {
    func fundingRouteWrapper(
        to destination: ChainAssetId,
        availability: ExchangerAvailabilityState
    ) -> CompoundOperationWrapper<Bool?> {
        fundingRouteWrapper(from: nil, to: destination, availability: availability)
    }
}

final class SwapTokensFlowState {
    let assetListObservable: AssetListModelObservable
    let priceStore: AssetExchangePriceStoring
    private(set) var assetExchangeParams: AssetExchangeGraphProvidingParams
    let generalLocalSubscriptionFactory: GeneralStorageSubscriptionFactoryProtocol
    let commissionPolicy: AssetExchangeCommissionPolicyProtocol

    private let exchangeService = Observable<NotEqualWrapper<AssetsExchangeServiceProtocol?>>(state: .init(value: nil))
    private weak var currentGraphProvider: AssetsExchangeGraphProviding?
    private var delayedCallExecProvider: WalletDelayedExecutionProviding?

    private(set) var hasExchangerEdges = false
    private(set) var onChainRecoveryId: UUID?

    init(
        assetListObservable: AssetListModelObservable,
        assetExchangeParams: AssetExchangeGraphProvidingParams
    ) {
        self.assetListObservable = assetListObservable
        self.assetExchangeParams = assetExchangeParams
        priceStore = AssetExchangePriceStore(assetListObservable: assetListObservable)

        generalLocalSubscriptionFactory = GeneralStorageSubscriptionFactory(
            chainRegistry: assetExchangeParams.chainRegistry,
            storageFacade: assetExchangeParams.substrateStorageFacade,
            operationManager: OperationManager(operationQueue: assetExchangeParams.operationQueue),
            logger: assetExchangeParams.logger
        )

        commissionPolicy = AssetExchangeCommissionPolicyFactory.createSwapPolicy(
            assetHubBeneficiaryAddresses: AssetExchangeCommissionConstants.assetHubBeneficiaryAddresses,
            logger: assetExchangeParams.logger
        )
    }

    deinit {
        exchangeService.state.value?.throttle()
        delayedCallExecProvider?.throttle()
    }
}

extension SwapTokensFlowState: SwapTokensFlowStateProtocol {
    var exchangerAvailability: ExchangerAvailabilityProtocol {
        ExchangerAvailability.shared
    }

    func fundingRouteWrapper(
        from origin: ChainAssetId?,
        to destination: ChainAssetId,
        availability: ExchangerAvailabilityState
    ) -> CompoundOperationWrapper<Bool?> {
        guard let currentGraphProvider else { return .createWithResult(nil) }

        let chainRegistry = assetExchangeParams.chainRegistry
        return currentGraphProvider.asyncWaitGraphWrapper().mapped { graph in
            guard ExchangerCatalogueGate().matchesFundingRoutes(
                to: destination, in: graph, availability: availability, chainRegistry: chainRegistry
            ) else {
                return nil
            }

            guard let origin else {
                return !graph.fetchAssetsIn(given: destination).isEmpty
            }

            let destinations = graph.fetchAssetsOut(given: origin)
            guard !destinations.isEmpty, let chain = chainRegistry.getChain(for: origin.chainId) else {
                return nil
            }

            // Pure EVM senders use only terminal exchanger edges. Hybrid chains can also use XCM.
            if chain.isPureEvm {
                return availability.region == .available ? destinations.contains(destination) : nil
            }

            if destinations.contains(destination) {
                return true
            }

            let canReceive = availability.catalogue?.assets.contains {
                $0.chainAssetId == destination && $0.canReceive
            }
            guard availability.region == .refused || canReceive == false else { return nil }

            return graph.excludesXcmRoute(from: origin, to: destination) ? false : nil
        }
    }

    func updateWallet(_ wallet: MetaAccountModel) {
        guard assetExchangeParams.updateWalletIfNeeded(wallet) else {
            return
        }

        currentGraphProvider = nil
        hasExchangerEdges = false
        onChainRecoveryId = nil
        exchangeService.state.value?.throttle()
        exchangeService.state = .init(value: nil)
        delayedCallExecProvider?.throttle()
        delayedCallExecProvider = nil
    }

    func subscribeAssetExchangeService(
        for target: AnyObject,
        onChange: @escaping (AssetsExchangeServiceProtocol) -> Void
    ) {
        _ = setupAssetExchangeService()

        exchangeService.addObserver(with: target, sendStateOnSubscription: true, queue: .main) { _, state in
            if let service = state.value {
                onChange(service)
            }
        }
    }

    func setupWalletDelayedCallExecProvider() -> WalletDelayedExecutionProviding {
        if let delayedCallExecProvider {
            return delayedCallExecProvider
        }

        let repository = WalletDelayedExecutionRepository(
            userStorageFacade: assetExchangeParams.userDataStorageFacade
        )

        let delayedCallExecProvider = WalletDelayedExecutionProvider(
            selectedWallet: assetExchangeParams.wallet,
            repository: repository,
            operationQueue: assetExchangeParams.operationQueue,
            logger: assetExchangeParams.logger
        )

        self.delayedCallExecProvider = delayedCallExecProvider

        delayedCallExecProvider.setup()

        return delayedCallExecProvider
    }

    func setupAssetExchangeService() -> AssetsExchangeServiceProtocol {
        if let service = exchangeService.state.value {
            return service
        }

        let exchangesStateMediator = AssetsExchangeStateMediator()

        let feeSupportProvider = AssetsExchangeFeeSupportProvider(
            feeSupportFetchersProvider: AssetExchangeFeeSupportFetchersProvider(
                chainRegistry: assetExchangeParams.chainRegistry,
                operationQueue: assetExchangeParams.operationQueue,
                logger: assetExchangeParams.logger
            ),
            operationQueue: assetExchangeParams.operationQueue,
            logger: assetExchangeParams.logger
        )

        let delayedCallExecProvider = setupWalletDelayedCallExecProvider()

        let pathCostEstimator = AssetsExchangePathCostEstimator(
            priceStore: priceStore,
            chainRegistry: assetExchangeParams.chainRegistry
        )

        let graphProvider = AssetExchangeFacade.createGraphProvider(
            for: assetExchangeParams,
            dependencies: AssetExchangeGraphProvidingDependencies(
                feeSupportProvider: feeSupportProvider,
                exchangesStateMediator: exchangesStateMediator,
                pathCostEstimator: pathCostEstimator,
                delayedCallExecProvider: delayedCallExecProvider,
                exchangerProvider: createExchangerProvider()
            )
        )

        currentGraphProvider = graphProvider
        graphProvider.subscribeGraph(self, notifyingIn: .main) { [weak self, weak graphProvider] graph in
            guard let self, let graphProvider, currentGraphProvider === graphProvider else {
                return
            }

            hasExchangerEdges = graph?.hasExchangerEdges ?? false
            onChainRecoveryId = graph?.onChainRecoveryId
        }

        let service = AssetsExchangeService(
            graphProvider: graphProvider,
            feeSupportProvider: feeSupportProvider,
            exchangesStateMediator: exchangesStateMediator,
            pathCostEstimator: pathCostEstimator,
            commissionPolicy: commissionPolicy,
            operationQueue: assetExchangeParams.operationQueue,
            logger: Logger.shared
        )

        service.setup()

        exchangeService.state = .init(value: service)

        return service
    }
}

private extension SwapTokensFlowState {
    func createExchangerProvider() -> ExchangerAssetsExchangeProvider {
        let params = assetExchangeParams
        let availability = exchangerAvailability
        let priceStore = priceStore

        return ExchangerAssetsExchangeProvider(
            availability: availability,
            chainRegistry: params.chainRegistry,
            pathCostEstimator: AssetsExchangePathCostEstimator(
                priceStore: priceStore,
                chainRegistry: params.chainRegistry
            ),
            operationQueue: params.operationQueue,
            logger: params.logger
        ) { graphProxy in
            ExchangerExecutionContext(
                wallet: params.wallet,
                apiClient: ExchangerApiClient.shared,
                availability: availability,
                store: SwapHistoryStore(storageFacade: params.userDataStorageFacade),
                tracker: ExchangerOrderTracker.shared,
                depositHostFactory: ExchangerDepositHostFactory(
                    wallet: params.wallet,
                    chainRegistry: params.chainRegistry,
                    signingWrapperFactory: params.signingWrapperFactory,
                    feeEstimatingFactory: AssetExchangeFeeEstimatingFactory(
                        graphProxy: graphProxy,
                        operationQueue: params.operationQueue,
                        feeBufferInPercentage: AssetExchangeFeeConstants.feeBufferInPercentage
                    ),
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    trackingFacade: TransactionTrackingFacade.shared,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),
                chainRegistry: params.chainRegistry,
                priceStore: priceStore,
                operationQueue: params.operationQueue,
                timeProvider: { Date() },
                logger: params.logger
            )
        }
    }
}

final class SwapPayAccountRouteCheck {
    private let state: SwapTokensFlowStateProtocol
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol
    private let callStore = CancellableCallStore()
    private var pending: (pay: ChainAssetId, receive: ChainAssetId, onUnsupported: () -> Void)?

    var availability: ExchangerAvailabilityState? {
        didSet { refresh() }
    }

    init(state: SwapTokensFlowStateProtocol, operationQueue: OperationQueue, logger: LoggerProtocol) {
        self.state = state
        self.operationQueue = operationQueue
        self.logger = logger
    }

    deinit {
        cancel()
    }

    func start(pay: ChainAssetId, receive: ChainAssetId, onUnsupported: @escaping () -> Void) {
        pending = (pay, receive, onUnsupported)
        refresh()
    }

    func cancel() {
        pending = nil
        callStore.cancel()
    }

    func refresh() {
        callStore.cancel()

        guard let pending, let availability, !availability.isRefreshing else { return }

        let hasCatalogue = availability.region == .available && availability.catalogue != nil
        guard hasCatalogue || availability.region == .refused else { return }

        executeCancellable(
            wrapper: state.fundingRouteWrapper(from: pending.pay, to: pending.receive, availability: availability),
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(supported):
                guard let supported else { return }

                self.pending = nil
                if !supported {
                    pending.onUnsupported()
                }
            case let .failure(error):
                logger.error("Pay route check failed: \(error)")
            }
        }
    }
}
