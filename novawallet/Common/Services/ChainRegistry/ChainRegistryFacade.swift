import Foundation

typealias ChainRegistryLazyClosure = () -> ChainRegistryProtocol

enum ChainRegistryFacade {
    private static let shared: (registry: ChainRegistryProtocol, routing: EvmRpcProxyRouting) = {
        let storage = SubstrateDataStorageFacade.shared
        let applicationHandlingProxy = SecurityLayerService.shared.applicationHandlingProxy
        let routing = EvmRpcProxyRouting(
            authProvider: NovaAuthFacade.shared,
            applicationHandler: applicationHandlingProxy.addApplicationHandler(),
            operationQueue: OperationManagerFacade.sharedDefaultQueue,
            logger: Logger.shared
        )

        let registry = ChainRegistryFactory.createDefaultRegistry(from: storage, proxyRouting: routing)

        return (registry, routing)
    }()

    static let sharedRegistry: ChainRegistryProtocol = shared.registry
    static let rpcProxyRouting: EvmRpcProxyRouting = shared.routing
}
