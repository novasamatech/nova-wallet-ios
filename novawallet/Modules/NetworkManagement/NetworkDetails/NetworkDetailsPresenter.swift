import Foundation
import Foundation_iOS

private typealias ModalActionsContext = (
    actions: [LocalizableResource<ActionManageViewModel>],
    context: ModalPickerClosureContext
)

final class NetworkDetailsPresenter {
    weak var view: NetworkDetailsViewProtocol?
    let wireframe: NetworkDetailsWireframeProtocol
    let interactor: NetworkDetailsInteractorInputProtocol

    private var chain: ChainModel
    private var needsSwitchRefresh = false
    private var snapshot: NetworkDetailsNodes?
    private var connectionStates: [String: NetworkNodeConnectionState] = [:]
    private var nodesIds: [String: UUID] = [:]
    private var nodes: [UUID: ChainNodeModel] = [:]

    private let viewModelFactory: NetworkDetailsViewModelFactory

    init(
        interactor: NetworkDetailsInteractorInputProtocol,
        wireframe: NetworkDetailsWireframeProtocol,
        chain: ChainModel,
        viewModelFactory: NetworkDetailsViewModelFactory,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.chain = chain
        self.viewModelFactory = viewModelFactory
        self.localizationManager = localizationManager
    }
}

// MARK: NetworkDetailsPresenterProtocol

extension NetworkDetailsPresenter: NetworkDetailsPresenterProtocol {
    func setup() {
        interactor.setup()
    }

    func setNetwork(enabled: Bool) {
        needsSwitchRefresh = true
        interactor.setNetworkConnection(enabled: enabled)
    }

    func setAutoBalance(enabled: Bool) {
        needsSwitchRefresh = true
        interactor.setAutoBalance(enabled: enabled)
    }

    func addNode() {
        wireframe.showAddNode(
            from: view,
            chainId: chain.chainId
        )
    }

    func selectNode(with id: UUID) {
        guard let node = nodes[id], snapshot?.canSelect(node) == true else {
            return
        }

        interactor.selectNode(node)
    }

    func manageNetwork() {
        openManageNetwork()
    }
}

// MARK: NetworkDetailsInteractorOutputProtocol

extension NetworkDetailsPresenter: NetworkDetailsInteractorOutputProtocol {
    func didReceive(_ chain: ChainModel, nodes updated: NetworkDetailsNodes) {
        let previous = snapshot
        let chainChanged = self.chain != chain
        self.chain = chain
        snapshot = updated

        guard
            let previous,
            !chainChanged,
            previous.nodes == updated.nodes,
            previous.novaNode == updated.novaNode,
            previous.allowsDeletion == updated.allowsDeletion,
            !needsSwitchRefresh,
            !selectionAvailabilityChanged(from: previous, to: updated)
        else {
            needsSwitchRefresh = false
            let monitored = Set(updated.monitorableNodes.values.map(\.url))
            let previousNova = previous?.novaNode?.url
            let currentNova = updated.novaNode?.url
            connectionStates = connectionStates.filter { url, _ in
                let roleChanged = previousNova != currentNova && (url == previousNova || url == currentNova)
                return monitored.contains(url) && !roleChanged
            }
            indexNodes(updated.nodes)
            provideViewModel()
            return
        }

        guard previous.selectedNode != updated.selectedNode else { return }

        if let node = previous.selectedNode {
            provideNodeViewModel(for: node)
        }

        if let node = updated.selectedNode {
            provideNodeViewModel(for: node)
        }
    }

    func didReceive(_ state: NetworkNodeConnectionState, for node: ChainNodeModel) {
        guard
            let url = node.getUrl(for: chain.chainId),
            snapshot?.monitorableNodes[url] == node,
            connectionStates[node.url] != state
        else {
            return
        }

        connectionStates[node.url] = state
        provideNodeViewModel(for: node)
    }

    func didDeleteNetwork() {
        wireframe.showNetworksList(from: view)
    }

    func didReceive(_ error: any Error) {
        if needsSwitchRefresh {
            needsSwitchRefresh = false
            provideViewModel()
        }

        wireframe.present(
            error: error,
            from: view,
            locale: selectedLocale
        )
    }
}

// MARK: Private

private extension NetworkDetailsPresenter {
    func selectionAvailabilityChanged(from previous: NetworkDetailsNodes, to updated: NetworkDetailsNodes) -> Bool {
        // With the same chain and rows, a pool change can only affect selection globally.
        guard let node = previous.selectedNode ?? updated.selectedNode else { return false }

        return previous.canSelect(node) != updated.canSelect(node)
    }

    func provideViewModel() {
        guard let snapshot else { return }

        let viewModel = viewModelFactory.createViewModel(
            for: chain,
            nodes: snapshot,
            nodesIds: nodesIds,
            connectionStates: connectionStates,
            onTapEdit: editNode(with:),
            onTapMore: manageNode(with:)
        )
        view?.update(with: viewModel)
    }

    func provideNodeViewModel(for node: ChainNodeModel) {
        guard let snapshot else { return }

        let section = viewModelFactory.createNodeUpdate(
            for: node,
            nodes: snapshot,
            nodesIds: nodesIds,
            connectionStates: connectionStates,
            actions: (edit: editNode(with:), more: manageNode(with:))
        )

        view?.updateNodes(with: section)
    }

    func indexNodes(_ sortedNodes: [ChainNodeModel]) {
        nodes = [:]

        for node in sortedNodes {
            let id = nodesIds[node.url] ?? UUID()
            nodesIds[node.url] = id
            nodes[id] = node
        }
    }

    func manageNode(with id: UUID) {
        guard let node = nodes[id], node.source == .user else { return }

        wireframe.showManageNode(
            from: view,
            node: node,
            onNodeEdit: { [weak self] in
                guard let self else { return }

                wireframe.showEditNode(
                    from: view,
                    node: node,
                    chainId: chain.chainId
                )
            },
            onNodeDelete: { [weak self] in
                self?.openDeleteNodeAlert(for: node)
            }
        )
    }

    func editNode(with id: UUID) {
        guard let node = nodes[id], node.source == .user else { return }

        wireframe.showEditNode(
            from: view,
            node: node,
            chainId: chain.chainId
        )
    }

    func openManageNetwork() {
        guard let view else {
            return
        }

        let modalActionsContext = createModalActionsContext()

        wireframe.presentActionsManage(
            from: view,
            actions: modalActionsContext.actions,
            title: LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.networkManageTitle()
            },
            delegate: self,
            context: modalActionsContext.context
        )
    }

    func openDeleteNodeAlert(for node: ChainNodeModel) {
        let alertViewModel = AlertPresentableViewModel(
            title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.networkNodeDeleteAlertTitle(),
            message: R.string(
                preferredLanguages: selectedLocale.rLanguages
            ).localizable.networkNodeDeleteAlertDescription(node.name),
            actions: [
                .init(
                    title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonCancel(),
                    style: .cancel
                ),
                .init(
                    title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonDelete(),
                    style: .destructive,
                    handler: { [weak self] in
                        self?.interactor.deleteNode(node)
                    }
                )
            ],
            closeAction: nil
        )
        wireframe.present(
            viewModel: alertViewModel,
            style: .alert,
            from: view
        )
    }

    func openDeleteNetworkAlert() {
        let alertViewModel = AlertPresentableViewModel(
            title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.networkManageDeleteAlertTitle(),
            message: R.string(
                preferredLanguages: selectedLocale.rLanguages
            ).localizable.networkManageDeleteAlertDescription(),
            actions: [
                .init(
                    title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonCancel(),
                    style: .cancel
                ),
                .init(
                    title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonDelete(),
                    style: .destructive,
                    handler: { [weak self] in
                        self?.interactor.deleteNetwork()
                    }
                )
            ],
            closeAction: nil
        )
        wireframe.present(
            viewModel: alertViewModel,
            style: .alert,
            from: view
        )
    }

    func createModalActionsContext() -> ModalActionsContext {
        let actionViewModels: [LocalizableResource<ActionManageViewModel>] = [
            LocalizableResource { locale in
                ActionManageViewModel(
                    icon: R.image.iconPencil(),
                    title: R.string(preferredLanguages: locale.rLanguages).localizable.networkManageEdit()
                )
            },
            LocalizableResource { locale in
                ActionManageViewModel(
                    icon: R.image.iconDelete(),
                    title: R.string(preferredLanguages: locale.rLanguages).localizable.networkManageDelete(),
                    style: .destructive
                )
            }
        ]

        let context = ModalPickerClosureContext { [weak self] index in
            guard
                let self,
                let manageAction = ManageActions(rawValue: index)
            else {
                return
            }

            switch manageAction {
            case .edit:
                guard let editNode = snapshot?.editNode else { return }

                wireframe.showEditNetwork(
                    from: view,
                    network: chain,
                    selectedNode: editNode
                )
            case .delete:
                openDeleteNetworkAlert()
            }
        }

        return (actionViewModels, context)
    }
}

// MARK: ModalPickerViewControllerDelegate

extension NetworkDetailsPresenter: ModalPickerViewControllerDelegate {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context: AnyObject?) {
        guard let context = context as? ModalPickerClosureContext else {
            return
        }
        context.process(selectedIndex: index)
    }
}

// MARK: Localizable

extension NetworkDetailsPresenter: Localizable {
    func applyLocalization() {
        guard let view, view.isSetup else {
            return
        }
        provideViewModel()
    }
}

private extension NetworkDetailsPresenter {
    enum ManageActions: Int {
        case edit = 0
        case delete
    }
}
