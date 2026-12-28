import Foundation

protocol NetworkDetailsViewProtocol: ControllerBackedProtocol {
    func update(with viewModel: NetworkDetailsViewLayout.Model)
    func updateNode(with viewModel: NetworkDetailsViewLayout.NodeModel)
}

protocol NetworkDetailsPresenterProtocol: AnyObject {
    func setup()
    func setNetwork(enabled: Bool)
    func setAutoBalance(enabled: Bool)
    func addNode()
    func selectNode(with id: UUID)
    func manageNetwork()
}

protocol NetworkDetailsInteractorInputProtocol: AnyObject {
    func setup()
    func setNetworkConnection(enabled: Bool)
    func setAutoBalance(enabled: Bool)
    func selectNode(_ node: ChainNodeModel)
    func deleteNode(_ node: ChainNodeModel)
    func deleteNetwork()
}

protocol NetworkDetailsInteractorOutputProtocol: AnyObject {
    func didReceive(_ chain: ChainModel, nodes: NetworkDetailsNodes)
    func didReceive(_ state: NetworkNodeConnectionState, for node: ChainNodeModel)
    func didDeleteNetwork()
    func didReceive(_ error: Error)
}

protocol NetworkDetailsWireframeProtocol: AlertPresentable, ErrorPresentable, ActionsManagePresentable {
    func showAddNode(
        from view: NetworkDetailsViewProtocol?,
        chainId: ChainModel.Id
    )
    func showEditNode(
        from view: NetworkDetailsViewProtocol?,
        node: ChainNodeModel,
        chainId: ChainModel.Id
    )
    func showManageNode(
        from view: NetworkDetailsViewProtocol?,
        node: ChainNodeModel,
        onNodeEdit: @escaping () -> Void,
        onNodeDelete: @escaping () -> Void
    )

    func showEditNetwork(
        from view: NetworkDetailsViewProtocol?,
        network: ChainModel,
        selectedNode: ChainNodeModel
    )

    func showNetworksList(from view: NetworkDetailsViewProtocol?)
}
