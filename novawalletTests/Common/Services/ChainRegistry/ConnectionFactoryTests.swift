import Cuckoo
import Foundation_iOS
import NovaAuth
import Operation_iOS
import SubstrateSdk
import XCTest
@testable import novawallet

final class ConnectionFactoryTests: XCTestCase {
    private var published: EvmRpcProxyRoute?

    func testEthereumRoutesOnlySecureNodesAndRecoversInvalidPins() throws {
        let (factory, route) = try makeFactory()
        let remote = makeNode("ws://socket.example", order: -2)
        let user = makeNode("Ws://custom.example", order: -1, source: .user)
        let http = makeNode("http://rpc.example", order: 2, source: .user)
        let legacy = makeNode("wss://infura.example/ws/v3/{INFURA_API_KEY}", order: 3)
        let invalid = [remote, user, http, legacy]
        let secureSocket = makeNode("WsS://socket.example/AbC", order: 0, source: .user)
        let secureHTTP = makeNode("HtTpS://rpc.example/Key?Token=XyZ", order: 1, source: .user)
        let wss = try XCTUnwrap(URL(string: "wss://socket.example/AbC"))
        let https = try XCTUnwrap(URL(string: "https://rpc.example/Key?Token=XyZ"))
        let duplicates: Set<ChainNodeModel> = [
            makeNode(route.wssUrl.absoluteString, order: 4),
            makeNode(route.httpsUrl.absoluteString, order: 5)
        ]

        for strategy in [ChainModel.NodeSwitchStrategy.roundRobin, .uniform] {
            let chain = makeChain(strategy: strategy, nodes: [secureSocket, secureHTTP] + invalid)
            let automatic = chain.adding(nodes: duplicates)
            XCTAssertEqual(factory.nodeUrls(for: automatic, webSocket: true), [route.wssUrl, wss])
            XCTAssertEqual(factory.nodeUrls(for: automatic, webSocket: false), [route.httpsUrl, https])

            for pin in invalid {
                let manual = chain.updatingConnectionMode(for: .manual(pin))
                XCTAssertEqual(factory.nodeUrls(for: manual, webSocket: true), [wss], pin.url)
                XCTAssertEqual(factory.nodeUrls(for: manual, webSocket: false), [https], pin.url)
            }
        }
    }

    func testNoSecureReplacementRejectsEthereumSocketsButOtherChainsKeepWS() throws {
        let (factory, _) = try makeFactory()
        published = nil
        let remote = makeNode("ws://remote.example", order: 0)
        let user = makeNode("ws://custom.example", order: 1, source: .user)
        let chain = makeChain(nodes: [remote, user])

        for node in [remote, user] {
            XCTAssertThrowsError(try factory.createConnection(for: node, chain: chain, delegate: nil)) { error in
                XCTAssertEqual(error as? ConnectionFactoryError, .invalidNode)
            }
            let pinned = chain.updatingConnectionMode(for: .manual(node))
            XCTAssertTrue(factory.nodeUrls(for: pinned, webSocket: true).isEmpty)
        }

        for mode in [ChainModel.ConnectionMode.autoBalanced, .novaRpc] {
            let network = chain.updatingConnectionMode(for: mode)
            XCTAssertTrue(factory.nodeUrls(for: network, webSocket: true).isEmpty)
            XCTAssertThrowsError(try factory.createConnection(for: network, delegate: nil)) { error in
                XCTAssertEqual(error as? ConnectionFactoryError, .noNodes)
            }
        }

        let stale = makeChain().updatingConnectionMode(for: .manual(remote))
        XCTAssertEqual(factory.nodeUrls(for: stale, webSocket: true), [try XCTUnwrap(wssNode.getUrl())])

        let other = makeChain(chainId: KnowChainId.polkadot, nodes: [remote, user])
        XCTAssertEqual(factory.nodeUrls(for: other, webSocket: true), [remote, user].compactMap { $0.getUrl() })
    }

    func testEmptyRoutePausesSocketUntilSecureRouteReturns() throws {
        let (factory, route) = try makeFactory()
        let remote = makeNode("ws://remote.example", order: 0)
        let chain = makeChain(nodes: [remote]).updatingConnectionMode(for: .novaRpc)
        let pool = makePool(factory: factory, chain: chain)
        let socket = try XCTUnwrap(pool.setupConnection(for: chain) as? MockConnection)
        XCTAssertEqual(socket.urls, [route.wssUrl])
        let disconnected = WebSocketEngine.State.notConnected(url: route.wssUrl)
        stub(socket.stateReporting) { stub in
            stub.state.get.thenReturn(disconnected)
        }

        published = nil
        XCTAssertThrowsError(try pool.setupConnection(for: chain)) { error in
            XCTAssertEqual(error as? ConnectionFactoryError, .noNodes)
        }
        XCTAssertEqual(socket.disconnectFlags, [true])
        pool.webSocketDidChangeState(socket, from: .connected(url: route.wssUrl), to: disconnected)
        XCTAssertEqual(socket.connectCount, 0)
        XCTAssertNil(pool.getConnection(for: chain.chainId))

        published = route
        pool.evmRpcProxyRoutesDidChange()
        XCTAssertEqual(socket.connectCount, 1)
        XCTAssertTrue(pool.getConnection(for: chain.chainId) === socket)
        let forwarding = try XCTUnwrap(pool.connectionFactory as? MockConnectionFactoryProtocol)
        verify(forwarding, times(1)).createConnection(for: any(), delegate: any())
    }

    func testRoutePublicationUpdatesBothRetainedConnections() throws {
        let (factory, route) = try makeFactory()
        let wss = try XCTUnwrap(wssNode.getUrl())
        let https = try XCTUnwrap(httpsNode.getUrl())
        let extra = makeNode("https://backup.example", order: 2)
        let backup = try XCTUnwrap(extra.getUrl())

        for mode in [ChainModel.ConnectionMode.autoBalanced, .novaRpc] {
            published = nil
            let chain = makeChain().updatingConnectionMode(for: mode)
            let pool = makePool(factory: factory, chain: chain)
            let socket = try pool.setupConnection(for: chain)
            let retained = try XCTUnwrap(pool.getOneShotConnection(for: chain) as? OneShotConnection)
            XCTAssertEqual(socket.urls, [wss])
            XCTAssertEqual(retained.urls, [https])

            _ = try pool.setupConnection(for: chain.adding(node: extra))
            published = route
            pool.evmRpcProxyRoutesDidChange()
            XCTAssertEqual(socket.urls, mode == .novaRpc ? [route.wssUrl] : [route.wssUrl, wss])
            XCTAssertEqual(retained.urls, mode == .novaRpc ? [route.httpsUrl] : [route.httpsUrl, https, backup])
        }

        published = nil
        let manual = makeChain().updatingConnectionMode(for: .manual(httpsNode))
        let pool = makePool(factory: factory, chain: manual)
        let retained = try XCTUnwrap(pool.getOneShotConnection(for: manual) as? OneShotConnection)
        published = route
        pool.evmRpcProxyRoutesDidChange()
        XCTAssertEqual(retained.urls, [https])
        let forwarding = try XCTUnwrap(pool.connectionFactory as? MockConnectionFactoryProtocol)
        verify(forwarding, never()).updateOneShotConnection(any(), chain: any())
    }

    func testManualSocketPinEvictsCachedHTTPSInEitherLookupOrder() throws {
        let (factory, route) = try makeFactory()
        let chain = makeChain()
        let nova = chain.updatingConnectionMode(for: .novaRpc)
        let manual = chain.updatingConnectionMode(for: .manual(wssNode))
        let pinned = try XCTUnwrap(wssNode.getUrl())
        let fallback = try XCTUnwrap(httpsNode.getUrl())
        XCTAssertThrowsError(try factory.createOneShotConnection(for: manual)) { error in
            XCTAssertEqual(error as? ConnectionFactoryError, .noNodes)
        }

        for lookupFirst in [false, true] {
            let pool = makePool(factory: factory, chain: nova)
            let socket = try pool.setupConnection(for: nova)
            let cached = try XCTUnwrap(pool.getOneShotConnection(for: nova) as? OneShotConnection)
            XCTAssertEqual(cached.urls, [route.httpsUrl])
            _ = try pool.setupConnection(for: chain)
            XCTAssertEqual(cached.urls, [route.httpsUrl, fallback])

            if lookupFirst {
                XCTAssertTrue(pool.getOneShotConnection(for: manual) === socket)
            }
            _ = try pool.setupConnection(for: manual)
            XCTAssertEqual(socket.urls, [pinned])
            if lookupFirst {
                XCTAssertTrue(pool.getOneShotConnection(for: manual) === socket)
            }

            _ = try pool.setupConnection(for: nova)
            XCTAssertEqual(socket.urls, [route.wssUrl])
            let restored = try XCTUnwrap(pool.getOneShotConnection(for: nova) as? OneShotConnection)
            XCTAssertFalse(restored === cached)
            XCTAssertEqual(restored.urls, [route.httpsUrl])

            _ = try pool.setupConnection(for: manual)
            XCTAssertTrue(pool.getOneShotConnection(for: manual) === socket)
        }
    }

    func testDisabledCustomNetworkOnlyRetainsAConfiguredEditTarget() throws {
        let first = makeNode("wss://first.example", order: 0, source: .user)
        let active = makeNode("wss://second.example", order: 1, source: .user)
        let chain = makeChain(chainId: "custom", nodes: [first, active], source: .user)
        let rows = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: active.getUrl())
        let lastEditURL = try XCTUnwrap(rows.editNode?.url)

        let renamed = active.updating(nil, "Renamed")
        let disabled = chain.replacing(active, with: renamed).updatingSyncMode(for: .disabled)
        let retained = NetworkDetailsNodes(chain: disabled, novaNode: nil, activeURL: nil, lastEditURL: lastEditURL)
        XCTAssertEqual(retained.editNode, renamed)
        XCTAssertNil(retained.selectedNode)
        XCTAssertTrue(retained.monitorableNodes.isEmpty)

        let reopened = NetworkDetailsNodes(chain: disabled, novaNode: nil, activeURL: nil)
        XCTAssertNil(reopened.editNode)
        let removed = disabled.removing(node: renamed)
        XCTAssertNil(NetworkDetailsNodes(chain: removed, novaNode: nil, activeURL: nil, lastEditURL: lastEditURL).editNode)
    }

    func testNovaRowsAllowSecurePinsAndKeepUserWSForManagementOnly() throws {
        let nova = try makeFactory().1.node
        let remote = makeNode("ws://remote.example", order: 2)
        let user = makeNode("Ws://remote.example", order: 3, source: .user)
        let chain = makeChain(nodes: [wssNode, httpsNode, remote, user])
        let socket = try XCTUnwrap(wssNode.getUrl())
        let rows = NetworkDetailsNodes(chain: chain, novaNode: nova, activeURL: socket)

        XCTAssertEqual(rows.nodes, [nova, wssNode, user])
        XCTAssertEqual(rows.selectedNode, wssNode)
        XCTAssertTrue(rows.canSelect(nova))
        XCTAssertEqual(rows.connectionMode(for: nova), .novaRpc)
        XCTAssertTrue(rows.canSelect(wssNode))
        XCTAssertEqual(rows.connectionMode(for: wssNode), .manual(wssNode))
        XCTAssertTrue(rows.isManagementOnly(user))
        XCTAssertFalse(rows.canSelect(user))
        XCTAssertNil(rows.connectionMode(for: remote))
        XCTAssertEqual(rows.monitorableNodes, [socket: wssNode, try XCTUnwrap(nova.getUrl()): nova])

        let edited = user.updating("wss://free.example")
        let refreshed = chain.replacing(user, with: makeNode(user.url, order: user.order))
        let saved = try XCTUnwrap(chain.replacingUserNode(user, with: edited))
        XCTAssertEqual(saved.nodes, Set([wssNode, httpsNode, remote, edited]))
        XCTAssertNil(refreshed.replacingUserNode(user, with: edited))
        XCTAssertNil(chain.replacingUserNode(user, with: user.updating("WsS://socket.example")))

        let disabled = NetworkDetailsNodes(chain: chain.updatingSyncMode(for: .disabled), novaNode: nova, activeURL: socket)
        XCTAssertTrue(disabled.nodes.contains(user))
        XCTAssertNil(disabled.selectedNode)
        XCTAssertTrue(disabled.monitorableNodes.isEmpty)

        let pinned = chain.updatingConnectionMode(for: .novaRpc)
        XCTAssertEqual(NetworkDetailsNodes(chain: pinned, novaNode: nil, activeURL: socket).selectedNode, wssNode)
        XCTAssertEqual(NetworkDetailsNodes(chain: pinned, novaNode: nova, activeURL: socket).selectedNode, nova)
    }
}

private extension ConnectionFactoryTests {
    var wssNode: ChainNodeModel { makeNode("wss://socket.example", order: 0) }
    var httpsNode: ChainNodeModel { makeNode("https://rpc.example", order: 1) }

    func makeNode(_ url: String, order: Int16, source: ChainNodeModel.Source = .remote) -> ChainNodeModel {
        ChainNodeModel(url: url, name: url, order: order, features: nil, source: source)
    }

    func makeChain(
        chainId: ChainModel.Id = KnowChainId.ethereum,
        strategy: ChainModel.NodeSwitchStrategy = .roundRobin,
        nodes: [ChainNodeModel]? = nil,
        source: ChainModel.Source = .remote
    ) -> ChainModel {
        ChainModel(
            chainId: chainId,
            parentId: nil,
            name: "Ethereum",
            assets: [],
            nodes: Set(nodes ?? [wssNode, httpsNode]),
            nodeSwitchStrategy: strategy,
            addressPrefix: 0,
            legacyAddressPrefix: nil,
            types: nil,
            icon: nil,
            options: [.ethereumBased, .noSubstrateRuntime],
            externalApis: nil,
            explorers: nil,
            order: 0,
            additional: nil,
            syncMode: .full,
            source: source,
            connectionMode: .autoBalanced
        )
    }

    func makeFactory() throws -> (ConnectionFactory, EvmRpcProxyRoute) {
        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://proxy.example"), generation: 1)
        let path = "/v1/erpc/evm/1"
        let route = try EvmRpcProxyRoute(
            context: context,
            socketClient: MockNovaAuthSocketClientProtocol(),
            path: path
        )
        published = route
        let routing = MockEvmRpcProxyRoutingProtocol()
        stub(routing) { stub in
            stub.route(for: any()).then { [unowned self] chainId in
                chainId == KnowChainId.ethereum ? published : nil
            }
        }

        let factory = ConnectionFactory(logger: Logger.shared, operationQueue: OperationQueue(), proxyRouting: routing)
        return (factory, route)
    }

    func makePool(factory: ConnectionFactory, chain: ChainModel) -> ConnectionPool {
        let socket = MockConnection()
        var urls = factory.nodeUrls(for: chain, webSocket: true)
        stub(socket.autobalancing) { stub in
            stub.urls.get.then { _ in urls }
            stub.changeUrls(any()).then { urls = $0 }
        }
        stub(socket.stateReporting) { stub in
            stub.state.get.then { _ in .connected(url: urls[0]) }
        }

        let forwarding = MockConnectionFactoryProtocol()
        stub(forwarding) { stub in
            stub.createConnection(for: any(), delegate: any()).thenReturn(socket)
            stub.updateConnection(any(), chain: any()).then { connection, chain in
                factory.updateConnection(connection, chain: chain)
            }
            stub.createOneShotConnection(for: any()).then { try factory.createOneShotConnection(for: $0) }
            stub.updateOneShotConnection(any(), chain: any()).then { connection, chain in
                factory.updateOneShotConnection(connection, chain: chain)
            }
        }

        return ConnectionPool(connectionFactory: forwarding, applicationHandler: ApplicationHandler())
    }
}
