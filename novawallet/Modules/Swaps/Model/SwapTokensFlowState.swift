import Foundation
import Operation_iOS

protocol SwapTokensFlowStateProtocol {
    var assetListObservable: AssetListModelObservable { get }

    var priceStore: AssetExchangePriceStoring { get }

    var generalLocalSubscriptionFactory: GeneralStorageSubscriptionFactoryProtocol { get }

    var exchangerAvailability: ExchangerAvailabilityProtocol { get }

    var hasExchangerEdges: Bool { get }

    func setupAssetExchangeService() -> AssetsExchangeServiceProtocol
    func setupWalletDelayedCallExecProvider() -> WalletDelayedExecutionProviding
}

final class SwapTokensFlowState {
    let assetListObservable: AssetListModelObservable
    let priceStore: AssetExchangePriceStoring
    let assetExchangeParams: AssetExchangeGraphProvidingParams
    let generalLocalSubscriptionFactory: GeneralStorageSubscriptionFactoryProtocol
    let commissionPolicy: AssetExchangeCommissionPolicyProtocol

    private var assetExchangeService: AssetsExchangeServiceProtocol?
    private var delayedCallExecProvider: WalletDelayedExecutionProviding?
    private lazy var exchangerProvider = createExchangerProvider()

    private(set) var hasExchangerEdges = false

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
        assetExchangeService?.throttle()
        assetExchangeService = nil
    }
}

extension SwapTokensFlowState: SwapTokensFlowStateProtocol {
    var exchangerAvailability: ExchangerAvailabilityProtocol {
        ExchangerAvailability.shared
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
        if let assetExchangeService {
            return assetExchangeService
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
                exchangerProvider: exchangerProvider
            )
        )

        graphProvider.subscribeGraph(self, notifyingIn: .main) { [weak self] graph in
            self?.hasExchangerEdges = graph?.hasExchangerEdges ?? false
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

        assetExchangeService = service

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
