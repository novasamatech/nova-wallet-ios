import Foundation

final class AssetExchangeFacade {
    static func createGraphProvider(
        for params: AssetExchangeGraphProvidingParams,
        dependencies: AssetExchangeGraphProvidingDependencies
    ) -> AssetsExchangeGraphProviding {
        let suffiencyProvider = AssetExchangeSufficiencyProvider()

        return AssetsExchangeGraphProvider(
            selectedWallet: params.wallet,
            chainRegistry: params.chainRegistry,
            supportedExchangeProviders: [
                CrosschainAssetsExchangeProvider(
                    wallet: params.wallet,
                    syncService: XcmTransfersSyncService(
                        config: params.config,
                        operationQueue: params.operationQueue,
                        logger: params.logger
                    ),
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: dependencies.pathCostEstimator,
                    fungibilityPreservationProvider: AssetFungibilityPreservationProvider.createFromKnownChains(),
                    signingWrapperFactory: params.signingWrapperFactory,
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),

                AssetsHydraExchangeProvider(
                    selectedWallet: params.wallet,
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: dependencies.pathCostEstimator,
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    exchangeStateRegistrar: dependencies.exchangesStateMediator,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),

                AssetsHubExchangeProvider(
                    wallet: params.wallet,
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: dependencies.pathCostEstimator,
                    signingWrapperFactory: params.signingWrapperFactory,
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    exchangeStateRegistrar: dependencies.exchangesStateMediator,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),

                dependencies.exchangerProvider
            ],
            feeSupportProvider: dependencies.feeSupportProvider,
            suffiencyProvider: suffiencyProvider,
            delayedCallExecProvider: dependencies.delayedCallExecProvider,
            operationQueue: params.operationQueue,
            logger: params.logger
        )
    }
}
