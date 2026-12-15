import Foundation

typealias ChainRegistryLazyClosure = () -> ChainRegistryProtocol

enum ChainRegistryFacade {
    private static let shared = ChainRegistryFactory.createRegistryWithRouting(from: SubstrateDataStorageFacade.shared)

    static let sharedRegistry: ChainRegistryProtocol = shared.registry
    static let rpcProxyRouting: EvmRpcProxyRouting = shared.routing
}
