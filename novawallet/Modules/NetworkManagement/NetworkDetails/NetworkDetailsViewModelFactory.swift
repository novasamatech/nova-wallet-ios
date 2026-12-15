import Foundation
import Foundation_iOS

class NetworkDetailsViewModelFactory {
    typealias Details = NetworkDetailsViewLayout.Model
    typealias Section = NetworkDetailsViewLayout.Section
    typealias Node = NetworkDetailsViewLayout.NodeModel
    typealias NodeActions = (edit: (UUID) -> Void, more: (UUID) -> Void)

    private let localizationManager: LocalizationManagerProtocol

    private let networkViewModelFactory: NetworkViewModelFactoryProtocol

    init(
        localizationManager: LocalizationManagerProtocol,
        networkViewModelFactory: NetworkViewModelFactoryProtocol
    ) {
        self.localizationManager = localizationManager
        self.networkViewModelFactory = networkViewModelFactory
    }

    func createViewModel(
        for chain: ChainModel,
        nodes snapshot: NetworkDetailsNodes,
        nodesIds: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState],
        onTapEdit: @escaping (UUID) -> Void,
        onTapMore: @escaping (UUID) -> Void
    ) -> Details {
        let customNodes = snapshot.nodes.filter { $0.source == .user }
        let remoteNodes = snapshot.nodes.filter { $0.source == .remote }

        var sections: [Section] = [
            createSwitchesSection(for: chain),
            createAddNodeSection(
                with: customNodes,
                snapshot: snapshot,
                nodesIds: nodesIds,
                connectionStates: connectionStates,
                actions: (edit: onTapEdit, more: onTapMore)
            )
        ]

        if !remoteNodes.isEmpty {
            let defaultNodesSection = createNodesSection(
                with: remoteNodes,
                snapshot: snapshot,
                nodesIds: nodesIds,
                connectionStates: connectionStates
            )

            sections.append(defaultNodesSection)
        }

        return Details(
            customNetwork: chain.source == .user,
            networkViewModel: networkViewModelFactory.createViewModel(from: chain),
            sections: sections
        )
    }

    func createNodeUpdate(
        for node: ChainNodeModel,
        nodes snapshot: NetworkDetailsNodes,
        nodesIds: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState],
        actions: NodeActions
    ) -> Section {
        Section(
            title: nil,
            rows: createNodeViewModels(
                for: [node],
                snapshot: snapshot,
                ids: nodesIds,
                connectionStates: connectionStates,
                actions: node.source == .user ? actions : nil
            )
        )
    }

    private func createNodesSection(
        with nodes: [ChainNodeModel],
        snapshot: NetworkDetailsNodes,
        nodesIds: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState]
    ) -> Section {
        Section(
            title: R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages
            ).localizable.networkDetailsDefaultNodesSectionTitle().uppercased(),
            rows: createNodeViewModels(
                for: nodes,
                snapshot: snapshot,
                ids: nodesIds,
                connectionStates: connectionStates,
                actions: nil
            )
        )
    }

    private func createAddNodeSection(
        with nodes: [ChainNodeModel],
        snapshot: NetworkDetailsNodes,
        nodesIds: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState],
        actions: NodeActions
    ) -> Section {
        var rows: [NetworkDetailsViewLayout.Row] = [
            .addCustomNode(
                .init(
                    title: R.string(
                        preferredLanguages: localizationManager.selectedLocale.rLanguages
                    ).localizable.networkDetailsAddCustomNode(),
                    icon: nil
                )
            )
        ]

        let nodeRows = createNodeViewModels(
            for: nodes,
            snapshot: snapshot,
            ids: nodesIds,
            connectionStates: connectionStates,
            actions: actions
        )

        rows.append(contentsOf: nodeRows)

        return Section(
            title: R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages
            ).localizable.networkDetailsCustomNodesSectionTitle().uppercased(),
            rows: rows
        )
    }
}

// MARK: Private

private extension NetworkDetailsViewModelFactory {
    func createSwitchesSection(for network: ChainModel) -> Section {
        Section(
            title: nil,
            rows: [
                .switcher(
                    .init(
                        underlyingViewModel: .init(
                            title: R.string(
                                preferredLanguages: localizationManager.selectedLocale.rLanguages
                            ).localizable.networkDetailsEnableConnection(),
                            icon: nil
                        ),
                        selectable: network.syncMode.enabled(),
                        enabled: network.chainId != KnowChainId.polkadot
                    )
                ),
                .switcher(
                    .init(
                        underlyingViewModel: .init(
                            title: R.string(
                                preferredLanguages: localizationManager.selectedLocale.rLanguages
                            ).localizable.networkDetailsAutoBalance(),
                            icon: nil
                        ),
                        selectable: network.connectionMode == .autoBalanced && network.syncMode.enabled(),
                        enabled: network.syncMode.enabled()
                    )
                )
            ]
        )
    }

    func createNodeViewModels(
        for nodes: [ChainNodeModel],
        snapshot: NetworkDetailsNodes,
        ids: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState],
        actions: NodeActions?
    ) -> [NetworkDetailsViewLayout.Row] {
        nodes.map {
            .node(
                createNodeViewModel(
                    for: $0,
                    snapshot: snapshot,
                    ids: ids,
                    connectionStates: connectionStates,
                    actions: actions
                )
            )
        }
    }

    func createNodeViewModel(
        for node: ChainNodeModel,
        snapshot: NetworkDetailsNodes,
        ids: [String: UUID],
        connectionStates: [String: NetworkNodeConnectionState],
        actions: NodeActions?
    ) -> Node {
        let strings = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable
        let managementOnly = snapshot.isManagementOnly(node)
        let state: NetworkNodeConnectionState = snapshot.enabled && !managementOnly
            ? connectionStates[node.url] ?? .connecting
            : .disconnected
        let connectionState: Node.ConnectionState = switch state {
        case .connecting:
            .connecting(strings.networkStatusConnecting().uppercased())
        case .disconnected:
            .disconnected
        case let .pinged(ping):
            createConnectionState(for: ping)
        case .unknown:
            .unknown(strings.commonUnknown().uppercased())
        }

        let accessory: Node.Accessory = if node.source == .user, !snapshot.allowsDeletion {
            .edit(R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable.commonEdit()
            )
        } else if node.source == .user {
            .more
        } else {
            .none
        }

        let dimmed = !snapshot.canSelect(node) ||
            (connectionState == .disconnected && snapshot.novaNode == nil)

        return Node(
            id: ids[node.url]!,
            name: node.name,
            url: trimUrlPath(urlString: node.url),
            connectionState: connectionState,
            selected: node == snapshot.selectedNode,
            dimmed: dimmed,
            managementOnly: managementOnly,
            custom: node.source == .user,
            accessory: accessory,
            onTapMore: actions?.more,
            onTapEdit: actions?.edit
        )
    }

    func createConnectionState(for ping: Int) -> Node.ConnectionState {
        let string = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages
        ).localizable.networkDetailsPingMilliseconds(ping).uppercased()

        return switch ping {
        case 0 ..< 100:
            .pinged(.low(string))
        case 100 ..< 500:
            .pinged(.medium(string))
        default:
            .pinged(.high(string))
        }
    }

    func trimUrlPath(urlString: String) -> String {
        var urlComponents = URLComponents(
            url: URL(string: urlString)!,
            resolvingAgainstBaseURL: false
        )
        urlComponents?.path = ""
        urlComponents?.queryItems = []

        let trimmedUrlString = urlComponents?
            .url?
            .absoluteString
            .trimmingCharacters(in: CharacterSet(charactersIn: "?"))

        return trimmedUrlString ?? urlString
    }
}
