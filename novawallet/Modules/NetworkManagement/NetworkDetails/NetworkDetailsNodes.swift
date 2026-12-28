import Foundation

struct NetworkDetailsNodes {
    let nodes: [ChainNodeModel]
    let selectedNode: ChainNodeModel?
    let editNode: ChainNodeModel?
    let novaNode: ChainNodeModel?
    let monitorableNodes: [URL: ChainNodeModel]
    let allowsDeletion: Bool

    let enabled: Bool
    private let allowsSelection: Bool
    private let manualNodes: [String: ChainNodeModel]
    private let managementOnly: Set<ChainNodeModel>

    init(chain: ChainModel, novaNode: ChainNodeModel?, activeURL: URL?, lastEditURL: String? = nil) {
        let supportsNova = EvmRpcProxyChains.pathByChainId[chain.chainId] != nil
        enabled = chain.syncMode.enabled()
        let nova = supportsNova ? novaNode : nil
        let rows = Self.makeRows(for: chain, nova: nova, supportsNova: supportsNova)

        nodes = rows.nodes
        self.novaNode = nova
        managementOnly = rows.restricted
        allowsDeletion = nodes.filter { $0 != nova }.count > 1
        monitorableNodes = enabled ? rows.endpoints : [:]
        manualNodes = rows.manual

        let active = activeURL.flatMap { rows.endpoints[$0] }
        let selected: ChainNodeModel?
        switch chain.connectionMode {
        case .manual:
            selected = rows.pin.flatMap { rows.endpoints[$0.url] }
            editNode = rows.pin?.node
        case .novaRpc:
            selected = nova ?? active
            editNode = enabled && nova == nil ? active : nil
        case .autoBalanced:
            let sole = !supportsNova && nodes.count == 1 ? nodes.first : nil
            selected = activeURL == nil ? nova ?? sole : active
            if enabled {
                editNode = selected == nova ? nil : selected
            } else if let lastEditURL {
                editNode = rows.manual[lastEditURL]
            } else {
                editNode = sole
            }
        }

        selectedNode = enabled ? selected : nil
        allowsSelection = chain.connectionMode != .autoBalanced || nova != nil || (supportsNova && selected == nil)
    }

    func canSelect(_ node: ChainNodeModel) -> Bool {
        allowsSelection && connectionMode(for: node) != nil
    }

    func isManagementOnly(_ node: ChainNodeModel) -> Bool {
        managementOnly.contains(node)
    }

    func connectionMode(for node: ChainNodeModel) -> ChainModel.ConnectionMode? {
        guard enabled else { return nil }

        if node == novaNode {
            return .novaRpc
        }

        return manualNodes[node.url].map(ChainModel.ConnectionMode.manual)
    }
}

private extension NetworkDetailsNodes {
    struct Rows {
        var nodes: [ChainNodeModel] = []
        var endpoints: [URL: ChainNodeModel] = [:]
        var restricted: Set<ChainNodeModel> = []
        var manual: [String: ChainNodeModel] = [:]
        var pin: (node: ChainNodeModel, url: URL)?
    }

    static func makeRows(for chain: ChainModel, nova: ChainNodeModel?, supportsNova: Bool) -> Rows {
        var rows = Rows()
        var seen: Set<URL> = []
        if let nova, let url = nova.getUrl(for: chain.chainId) {
            rows.nodes.append(nova)
            rows.endpoints[url] = nova
            seen.insert(url)
        }

        let configured = chain.nodes.sorted {
            $0.order == $1.order ? $0.url < $1.url : $0.order < $1.order
        }
        let websocket = NSPredicate.ws
        for node in configured {
            guard let url = node.getUrl(for: chain.chainId) else { continue }

            let restricted = supportsNova && node.source == .user && url.scheme == "ws"
            if supportsNova, !restricted {
                guard url.isEligibleEthereumSocket else { continue }
            } else {
                let candidate = restricted ? url.absoluteString.lowercased() : url.absoluteString
                guard websocket.evaluate(with: candidate) else { continue }
            }

            if !restricted, case let .manual(pin) = chain.connectionMode, pin.url == node.url {
                rows.pin = (node, url)
            }

            guard seen.insert(url).inserted else { continue }

            rows.nodes.append(node)
            if restricted {
                rows.restricted.insert(node)
            } else {
                rows.endpoints[url] = node
                rows.manual[node.url] = node
            }
        }

        return rows
    }
}
