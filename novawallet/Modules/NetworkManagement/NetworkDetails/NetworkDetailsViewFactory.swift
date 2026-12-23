import Foundation
import Foundation_iOS
import Operation_iOS

struct NetworkDetailsViewFactory {
    static func createView(with chain: ChainModel) -> NetworkDetailsViewProtocol? {
        let proxyRouting = ChainRegistryFacade.rpcProxyRouting
        let connectionFactory = ConnectionFactory(
            logger: Logger.shared,
            operationQueue: OperationManagerFacade.assetsSyncQueue,
            proxyRouting: proxyRouting
        )

        let chainRegistry = ChainRegistryFacade.sharedRegistry

        let repository = SubstrateRepositoryFactory().createChainRepository()

        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated

        let monitor = NetworkNodeMonitor(
            connectionFactory: connectionFactory,
            nodePingOperationFactory: NodePingOperationFactory(),
            operationQueue: operationQueue
        )

        let interactor = NetworkDetailsInteractor(
            chain: chain,
            eventCenter: EventCenter.shared,
            chainRegistry: chainRegistry,
            proxyRouting: proxyRouting,
            repository: repository,
            monitor: monitor,
            operationQueue: operationQueue
        )

        let wireframe = NetworkDetailsWireframe()

        let viewModelFactory = NetworkDetailsViewModelFactory(
            localizationManager: LocalizationManager.shared,
            networkViewModelFactory: NetworkViewModelFactory()
        )

        let presenter = NetworkDetailsPresenter(
            interactor: interactor,
            wireframe: wireframe,
            chain: chain,
            viewModelFactory: viewModelFactory,
            localizationManager: LocalizationManager.shared
        )

        let view = NetworkDetailsViewController(presenter: presenter)

        presenter.view = view
        interactor.presenter = presenter

        return view
    }
}
