import Foundation
import SubstrateSdk
import Foundation_iOS

protocol ConnectionFactoryProtocol {
    func createConnection(
        for chain: ChainNodeConnectable,
        delegate: WebSocketEngineDelegate?
    ) throws -> ChainConnection

    func createConnection(
        for node: ChainNodeModel,
        chain: ChainNodeConnectable,
        delegate: WebSocketEngineDelegate?
    ) throws -> ChainConnection

    func updateConnection(
        _ connection: ChainConnection,
        chain: ChainNodeConnectable
    ) -> Bool

    func updateOneShotConnection(
        _ connection: OneShotConnection,
        chain: ChainNodeConnectable
    )

    func createOneShotConnection(for chain: ChainNodeConnectable) throws -> OneShotConnection
}

final class ConnectionFactory {
    let logger: SDKLoggerProtocol
    let operationQueue: OperationQueue
    private let proxyRouting: EvmRpcProxyRoutingProtocol?

    init(
        logger: SDKLoggerProtocol,
        operationQueue: OperationQueue,
        proxyRouting: EvmRpcProxyRoutingProtocol? = nil
    ) {
        self.logger = logger
        self.operationQueue = operationQueue
        self.proxyRouting = proxyRouting
    }

    func nodeUrls(for chain: ChainNodeConnectable, webSocket: Bool) -> [URL] {
        let predicate: NSPredicate = webSocket ? .ws : .urlPredicate

        if case .manual = chain.connectionMode {
            return extractNodeUrls(from: chain, schemaPredicate: predicate)
        }

        guard let route = proxyRouting?.route(for: chain.chainId) else {
            return extractNodeUrls(from: chain, schemaPredicate: predicate)
        }

        let proxyUrl = webSocket ? route.wssUrl : route.httpsUrl
        if chain.connectionMode == .novaRpc {
            return [proxyUrl]
        }

        let urls = extractNodeUrls(from: chain, schemaPredicate: predicate)
        return [proxyUrl] + urls.filter { $0 != proxyUrl }
    }
}

enum ConnectionFactoryError: Error {
    case noNodes
    case invalidNode
}

extension ConnectionFactory: ConnectionFactoryProtocol {
    func createConnection(
        for chain: ChainNodeConnectable,
        delegate: WebSocketEngineDelegate?
    ) throws -> ChainConnection {
        try createConnection(
            urls: nodeUrls(for: chain, webSocket: true),
            for: chain,
            delegate: delegate
        )
    }

    func createConnection(
        for node: ChainNodeModel,
        chain: ChainNodeConnectable,
        delegate: WebSocketEngineDelegate?
    ) throws -> ChainConnection {
        guard let url = node.getUrl(for: chain.chainId),
              EvmRpcProxyChains.pathByChainId[chain.chainId] == nil || url.isEligibleEthereumSocket else {
            throw ConnectionFactoryError.invalidNode
        }

        return try createConnection(
            urls: [url],
            for: chain,
            delegate: delegate
        )
    }

    func updateConnection(_ connection: ChainConnection, chain: ChainNodeConnectable) -> Bool {
        let newUrls = nodeUrls(for: chain, webSocket: true)

        if newUrls.isEmpty, EvmRpcProxyChains.pathByChainId[chain.chainId] != nil {
            connection.disconnect(true)
            return false
        }

        if Set(connection.urls) != Set(newUrls) {
            connection.changeUrls(newUrls)
        }

        return true
    }

    func createOneShotConnection(for chain: ChainNodeConnectable) throws -> OneShotConnection {
        let urls = nodeUrls(for: chain, webSocket: false)

        let nodeSwitcher = JSONRRPCodeNodeSwitcher(codes: ConnectionNodeSwitchCode.allCodes)

        guard
            let connection = HTTPEngine(
                urls: urls,
                operationQueue: operationQueue,
                customNodeSwitcher: nodeSwitcher,
                timeout: TimeInterval(JSONRPCTimeout.withNodeSwitch),
                name: chain.name,
                logger: logger
            ) else {
            throw ConnectionFactoryError.noNodes
        }

        return connection
    }

    func updateOneShotConnection(
        _ connection: OneShotConnection,
        chain: ChainNodeConnectable
    ) {
        let newUrls = nodeUrls(for: chain, webSocket: false)

        if Set(connection.urls) != Set(newUrls) {
            connection.changeUrls(newUrls)
        }
    }

    private func createConnection(
        urls: [URL],
        for chain: ChainNodeConnectable,
        delegate: WebSocketEngineDelegate?
    ) throws -> ChainConnection {
        let healthCheckMethod: HealthCheckMethod = chain.hasSubstrateRuntime ? .substrate : .websocketPingPong
        let nodeSwitcher = JSONRRPCodeNodeSwitcher(codes: ConnectionNodeSwitchCode.allCodes)

        let transportFactory = ConnectionTransportFactory(
            chainId: chain.chainId,
            proxyRouting: proxyRouting,
            operationQueue: operationQueue
        )

        guard
            let connection = WebSocketEngine(
                urls: urls,
                connectionFactory: transportFactory,
                customNodeSwitcher: nodeSwitcher,
                healthCheckMethod: healthCheckMethod,
                name: chain.name,
                logger: logger
            ) else {
            throw ConnectionFactoryError.noNodes
        }

        connection.delegate = delegate
        return connection
    }

    private func resolvedUrl(for node: ChainNodeModel, chain: ChainNodeConnectable) -> URL? {
        guard let url = node.getUrl(for: chain.chainId) else { return nil }

        guard EvmRpcProxyChains.pathByChainId[chain.chainId] != nil else { return url }

        if url.scheme == "https" || (node.source == .remote && url.scheme == "http") {
            return url
        }

        return url.isEligibleEthereumSocket ? url : nil
    }

    private func extractNodeUrls(
        from chain: ChainNodeConnectable,
        schemaPredicate: NSPredicate
    ) -> [URL] {
        let usesProxyRoutes = EvmRpcProxyChains.pathByChainId[chain.chainId] != nil

        func matchesLane(_ node: ChainNodeModel) -> Bool {
            let candidate = usesProxyRoutes ? node.url.lowercased() : node.url
            return schemaPredicate.evaluate(with: candidate)
        }

        if case let .manual(selectedNode) = chain.connectionMode,
           let url = resolvedUrl(for: selectedNode, chain: chain) {
            return matchesLane(selectedNode) ? [url] : []
        }

        let filteredNodes = chain.nodes.filter(matchesLane)
        let nodes: [ChainNodeModel]

        switch chain.nodeSwitchStrategy {
        case .roundRobin:
            nodes = filteredNodes.sorted(by: { $0.order < $1.order })
        case .uniform:
            nodes = filteredNodes.shuffled()
        }

        return nodes.compactMap { resolvedUrl(for: $0, chain: chain) }
    }
}

extension ChainNodeModel {
    func getUrl(for chainId: ChainModel.Id) -> URL? {
        let resolved = getUrl()
        guard EvmRpcProxyChains.pathByChainId[chainId] != nil, let url = resolved, let scheme = url.scheme,
              scheme != scheme.lowercased() else {
            return resolved
        }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = scheme.lowercased()
        return components?.url
    }
}

extension URL {
    var isEligibleEthereumSocket: Bool {
        scheme == "wss" && NSPredicate.ws.evaluate(with: absoluteString.lowercased())
    }
}
