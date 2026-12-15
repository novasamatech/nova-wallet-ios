import Cuckoo
import Foundation_iOS
import NovaAuth
import Operation_iOS
import SubstrateSdk
import XCTest
@testable import novawallet

final class ConnectionFactoryTests: XCTestCase {
    func testNativeHistoryUsesCurrentConnectionAfterManualPin() throws {
        let (factory, _) = try makeFactory()
        let chain = makeChain()
        let https = try factory.createOneShotConnection(for: chain)
        let socket = MockConnection()
        var current: JSONRPCEngine = https
        let registry = MockChainRegistryProtocol()
        stub(registry) { stub in
            stub.getChain(for: equal(to: chain.chainId)).thenReturn(chain)
            stub.getOneShotConnection(for: equal(to: chain.chainId)).then { _ in current }
        }

        let queue = OperationQueue()
        queue.isSuspended = true
        defer {
            queue.cancelAllOperations()
            queue.isSuspended = false
        }

        let accountId = Data(repeating: 1, count: 20)
        let updater = try EvmTransactionHistoryUpdaterFactory(
            storageFacade: SubstrateStorageTestFacade(),
            chainRegistry: registry,
            eventCenter: MockEventCenterProtocol(),
            operationQueue: queue,
            logger: Logger.shared
        ).createNativeAssetHistoryUpdater(
            for: accountId,
            chainAssetId: ChainAssetId(chainId: chain.chainId, assetId: 0)
        )

        updater.processEvmNativeTransactions(from: 1)
        let first = try XCTUnwrap(queue.operations.first as? JSONRPCOperation<JSON, EthereumBlockObject>)
        current = socket
        let transaction = EthereumBlockObject.Transaction(
            hash: Data(repeating: 2, count: 32),
            sender: accountId,
            input: Data(),
            recepient: Data(repeating: 3, count: 20),
            amount: 1
        )
        first.result = .success(EthereumBlockObject(transactions: [transaction], timestamp: 1))
        let completion = try XCTUnwrap(first.completionBlock)
        first.completionBlock = nil
        completion()

        let receipts = queue.operations.compactMap { $0 as? JSONRPCListOperation<EthereumTransactionReceipt?> }
        let receipt = try XCTUnwrap(receipts.first)
        XCTAssertTrue(receipt.engine === socket)
        XCTAssertEqual(receipt.parameters, [transaction.hash.toHex(includePrefix: true)])

        updater.processEvmNativeTransactions(from: 2)
        let blocks = queue.operations.compactMap { $0 as? JSONRPCOperation<JSON, EthereumBlockObject> }
        let second = try XCTUnwrap(blocks.first { $0 !== first })

        XCTAssertTrue(first.engine === https)
        XCTAssertTrue(second.engine === socket)
    }

    func testRoutePublicationUsesDelegateStateAndAppliesDeferredUpdateOnce() throws {
        let chain = makeChain()
        let url = try XCTUnwrap(wssNode.getUrl())
        let notification = Notification(name: Notification.Name("lifecycle"))

        let cases: [(WebSocketEngine.State, Bool, Int)] = [
            (.connected(url: url), false, 1),
            (.notConnected(url: url), false, 0),
            (.connected(url: url), true, 0)
        ]

        for (state, background, immediateUpdates) in cases {
            let socket = MockConnection()
            let factory = MockConnectionFactoryProtocol()
            var updates = 0
            stub(factory) { stub in
                stub.createConnection(for: any(), delegate: any()).thenReturn(socket)
                stub.updateConnection(any(), chain: any()).then { _, _ in updates += 1 }
            }

            let pool = ConnectionPool(connectionFactory: factory, applicationHandler: ApplicationHandler())
            _ = try pool.setupConnection(for: chain)
            pool.webSocketDidChangeState(socket, from: .connecting(url: url), to: state)
            if background {
                pool.didReceiveDidEnterBackground(notification: notification)
            }

            pool.evmRpcProxyRoutesDidChange()
            XCTAssertEqual(updates, immediateUpdates)

            if background {
                pool.webSocketDidChangeState(socket, from: state, to: .connecting(url: url))
                XCTAssertEqual(updates, 0)
            }

            pool.didReceiveDidBecomeActive(notification: notification)
            pool.didReceiveDidBecomeActive(notification: notification)
            XCTAssertEqual(updates, 1)
        }
    }

    func testRoutePublishedDuringForegroundReconnectAppliesOnConnectingCallbackOnce() throws {
        let chain = makeChain()
        let url = try XCTUnwrap(wssNode.getUrl())
        let notification = Notification(name: Notification.Name("lifecycle"))
        let socket = MockConnection()
        let factory = MockConnectionFactoryProtocol()
        var updates = 0
        stub(factory) { stub in
            stub.createConnection(for: any(), delegate: any()).thenReturn(socket)
            stub.updateConnection(any(), chain: any()).then { _, _ in updates += 1 }
        }

        let pool = ConnectionPool(connectionFactory: factory, applicationHandler: ApplicationHandler())
        _ = try pool.setupConnection(for: chain)
        pool.didReceiveDidEnterBackground(notification: notification)
        pool.webSocketDidChangeState(socket, from: .connected(url: url), to: .notConnected(url: url))
        pool.didReceiveDidBecomeActive(notification: notification)
        pool.evmRpcProxyRoutesDidChange()
        XCTAssertEqual(updates, 0)

        pool.webSocketDidChangeState(socket, from: .notConnected(url: url), to: .connecting(url: url))
        XCTAssertEqual(updates, 1)

        pool.webSocketDidChangeState(socket, from: .connecting(url: url), to: .connected(url: url))
        pool.didReceiveDidBecomeActive(notification: notification)
        XCTAssertEqual(updates, 1)
    }

    func testAutoBalancedEthereumPutsProxyFirst() throws {
        let (factory, route) = try makeFactory()
        let wssUrl = try XCTUnwrap(wssNode.getUrl())
        let httpsUrl = try XCTUnwrap(httpsNode.getUrl())
        let duplicateNodes = [
            makeNode(route.wssUrl.absoluteString, order: 2),
            makeNode(route.httpsUrl.absoluteString, order: 3)
        ]

        for strategy in [ChainModel.NodeSwitchStrategy.roundRobin, .uniform] {
            let chain = makeChain(strategy: strategy, additionalNodes: duplicateNodes)

            XCTAssertEqual(factory.nodeUrls(for: chain, webSocket: true), [route.wssUrl, wssUrl])
            XCTAssertEqual(factory.nodeUrls(for: chain, webSocket: false), [route.httpsUrl, httpsUrl])
        }
    }

    func testConnectionModesRoundTripWithoutStoringNovaNode() throws {
        let storage = SubstrateStorageTestFacade()
        let repository: CoreDataRepository<ChainModel, CDChain> = storage.createRepository(
            mapper: AnyCoreDataMapper(ChainModelMapper())
        )
        let queue = OperationQueue()
        let modes: [ChainModel.ConnectionMode] = [.manual(wssNode), .novaRpc, .autoBalanced]
        XCTAssertEqual(modes.map(\.rawValue), [0, 2, 1])

        for mode in modes {
            let chain = makeChain().updatingConnectionMode(for: mode)
            let save = repository.saveOperation({ [chain] }, { [] })
            let fetch = repository.fetchAllOperation(with: RepositoryFetchOptions())
            fetch.addDependency(save)
            let completed = expectation(description: "Read back connection mode")
            fetch.completionBlock = { completed.fulfill() }
            queue.addOperations([save, fetch], waitUntilFinished: false)
            wait(for: [completed], timeout: Constants.defaultExpectationDuration)

            _ = try save.extractNoCancellableResultData()
            let restored = try XCTUnwrap(fetch.extractNoCancellableResultData().first)
            XCTAssertEqual(restored.connectionMode, mode)
            XCTAssertEqual(restored.nodes, chain.nodes)
        }
    }

    func testNovaPinUsesOnlyPublishedRouteAndRecoversConfiguredNodesWhenUnavailable() throws {
        let (_, route) = try makeFactory()
        let routing = MockEvmRpcProxyRoutingProtocol()
        var published: EvmRpcProxyRoute?
        stub(routing) { stub in
            stub.route(for: any()).then { _ in published }
        }

        let factory = ConnectionFactory(logger: Logger.shared, operationQueue: OperationQueue(), proxyRouting: routing)
        let disabled = ConnectionFactory(logger: Logger.shared, operationQueue: OperationQueue())
        let chain = makeChain().updatingConnectionMode(for: .novaRpc)
        let wss = try XCTUnwrap(wssNode.getUrl())
        let https = try XCTUnwrap(httpsNode.getUrl())
        for candidate in [disabled, factory] {
            XCTAssertEqual(candidate.nodeUrls(for: chain, webSocket: true), [wss])
            XCTAssertEqual(candidate.nodeUrls(for: chain, webSocket: false), [https])
        }

        let pool = ConnectionPool(connectionFactory: factory, applicationHandler: ApplicationHandler())
        let oneShot = try XCTUnwrap(pool.getOneShotConnection(for: chain) as? OneShotConnection)
        XCTAssertEqual(oneShot.urls, [https])
        let socket = MockConnection()
        var urls = [wss]
        stub(socket.autobalancing) { stub in
            stub.urls.get.then { _ in urls }
            stub.changeUrls(any()).then { urls = $0 }
        }

        published = route
        pool.evmRpcProxyRoutesDidChange()
        factory.updateConnection(socket, chain: chain)
        XCTAssertEqual(socket.urls, [route.wssUrl])
        XCTAssertEqual(oneShot.urls, [route.httpsUrl])

        published = nil
        pool.evmRpcProxyRoutesDidChange()
        factory.updateConnection(socket, chain: chain)
        XCTAssertEqual(socket.urls, [wss])
        XCTAssertEqual(oneShot.urls, [https])
    }

    func testManualModeNeverProxies() throws {
        let (factory, _) = try makeFactory()
        let chain = makeChain().updatingConnectionMode(for: .manual(wssNode))

        XCTAssertEqual(factory.nodeUrls(for: chain, webSocket: true), [try XCTUnwrap(wssNode.getUrl())])
        XCTAssertTrue(factory.nodeUrls(for: chain, webSocket: false).isEmpty)
        XCTAssertThrowsError(try factory.createOneShotConnection(for: chain)) { error in
            guard case .noNodes? = error as? ConnectionFactoryError else {
                return XCTFail("Expected no eligible HTTPS node, received \(error)")
            }
        }
    }

    func testEthereumExcludesCleartextFromAutomaticAndRecoveryRoutes() throws {
        let (factory, route) = try makeFactory()
        let legacy = makeNode("wss://infura.example/ws/v3/{INFURA_API_KEY}", order: 0)
        let ws = makeNode("ws://node.example.org", order: -2, source: .user)
        let http = makeNode("http://node.example.org", order: -1, source: .user)
        let wssUrl = try XCTUnwrap(wssNode.getUrl())
        let httpsUrl = try XCTUnwrap(httpsNode.getUrl())

        XCTAssertNil(legacy.getUrl())
        for strategy in [ChainModel.NodeSwitchStrategy.roundRobin, .uniform] {
            let chain = makeChain(strategy: strategy, additionalNodes: [legacy, ws, http])
            XCTAssertEqual(factory.nodeUrls(for: chain, webSocket: true), [route.wssUrl, wssUrl])
            XCTAssertEqual(factory.nodeUrls(for: chain, webSocket: false), [route.httpsUrl, httpsUrl])

            for pin in [legacy, ws, http] {
                let manual = chain.updatingConnectionMode(for: .manual(pin))
                XCTAssertEqual(factory.nodeUrls(for: manual, webSocket: true), [wssUrl])
                XCTAssertEqual(factory.nodeUrls(for: manual, webSocket: false), [httpsUrl])
            }
        }
    }

    func testNodeValidationRejectsEthereumUserWsBeforeProbing() throws {
        let factory = MockConnectionFactoryProtocol()
        var probed: [String] = []
        stub(factory) { stub in
            stub.createConnection(for: any(), chain: any(), delegate: any()).then { node, _, _ in
                probed.append(node.url)
                return MockConnection()
            }
        }

        let ws = makeNode("ws://node.example.org", order: 0, source: .user)
        let chain = makeChain(additionalNodes: [ws])
        let connector = NodeConnector(factory: factory, chain: chain)
        let added = ws.updating("Ws://new.example.org")
        let renamed = ws.updating(nil, "Renamed")
        let edits: [(ChainNodeModel, ChainNodeModel?)] = [(added, nil), (renamed, ws)]
        for (node, existing) in edits {
            XCTAssertThrowsError(
                try connector.connect(to: node, replacing: existing, chain: chain, urlPredicate: .ws)
            ) {
                guard case .wrongFormat? = $0 as? NetworkNodeConnectingError else {
                    return XCTFail("Expected wrongFormat, received \($0)")
                }
            }
        }
        XCTAssertTrue(probed.isEmpty)

        let secure = ws.updating("WsS://Node.example.org/Token")
        _ = try connector.connect(to: secure, replacing: ws, chain: chain, urlPredicate: .ws)
        let other = makeChain(chainId: KnowChainId.polkadot)
        let otherNode = ws.updating("ws://other.example.org")
        _ = try connector.connect(to: otherNode, replacing: nil, chain: other, urlPredicate: .ws)
        XCTAssertEqual(probed, [secure.url, otherNode.url])
    }

    func testNameOnlyEditIgnoresReorderedUserNode() throws {
        let original = makeNode("wss://node.example.org", order: 2, source: .user)
        let chain = makeChain(additionalNodes: [original.updatingOrder(5)])
        let factory = MockConnectionFactoryProtocol()
        stub(factory) { stub in
            stub.createConnection(for: any(), chain: any(), delegate: any()).thenReturn(MockConnection())
        }
        let connector = NodeConnector(factory: factory, chain: chain)

        let edited = original.updating(nil, "Renamed")
        _ = try connector.connect(
            to: edited,
            replacing: original,
            chain: chain,
            urlPredicate: .ws
        )

        let saved = try XCTUnwrap(chain.replacingUserNode(original, with: edited))
        XCTAssertEqual(saved.nodes, Set([wssNode, httpsNode, edited.updatingOrder(5)]))
    }

    func testEditCannotRestoreDeletedNodeOrReplaceRemoteNode() {
        let original = makeNode("wss://node.example.org", order: 2, source: .user)
        let edited = original.updating("wss://new.example.org")
        let remote = makeNode(original.url, order: 3)

        XCTAssertNil(makeChain().replacingUserNode(original, with: edited))
        XCTAssertNil(makeChain(additionalNodes: [remote]).replacingUserNode(original, with: edited))
    }

    func testEditRechecksDestinationAfterConfigRefresh() throws {
        let original = makeNode("wss://node.example.org", order: 2, source: .user)
        let edited = original.updating("wss://new.example.org/Path?Key=Value")
        let before = makeChain(additionalNodes: [original])
        XCTAssertNotNil(before.replacingUserNode(original, with: edited))

        for url in [edited.url, "WsS://new.example.org/Path?Key=Value"] {
            let remote = makeNode(url, order: 3)
            let refreshed = makeChain(additionalNodes: [original, remote])
            XCTAssertNil(refreshed.replacingUserNode(original, with: edited))

            let distinct = edited.updating("wss://new.example.org/Path?Key=value")
            let saved = try XCTUnwrap(refreshed.replacingUserNode(original, with: distinct))
            XCTAssertEqual(saved.nodes, Set([wssNode, httpsNode, distinct, remote]))
        }
    }

    func testEthereumNodeAddAndEditRejectSchemeOnlyDuplicates() throws {
        let stored = makeNode("wss://node.example.org/Path?Key=Value", order: 2, source: .user)
        let other = makeNode("wSs://other.example.org", order: 3, source: .user)
        let chain = makeChain(additionalNodes: [stored, other])
        let factory = MockConnectionFactoryProtocol()
        stub(factory) { stub in
            stub.createConnection(for: any(), chain: any(), delegate: any()).thenReturn(MockConnection())
        }
        let connector = NodeConnector(factory: factory, chain: chain)
        let duplicate = stored.updating("WsS://node.example.org/Path?Key=Value")

        let edits: [(ChainNodeModel, ChainNodeModel?, ChainNodeModel)] = [
            (duplicate, nil, stored),
            (stored.updating("wss://other.example.org"), stored, other)
        ]
        for (node, existing, expected) in edits {
            XCTAssertThrowsError(
                try connector.connect(to: node, replacing: existing, chain: chain, urlPredicate: .ws)
            ) {
                guard case let .alreadyExists(match, _)? = $0 as? NetworkNodeConnectingError else {
                    return XCTFail("Expected duplicate node, received \($0)")
                }
                XCTAssertEqual(match, expected)
            }
        }
        verify(factory, never()).createConnection(for: any(), chain: any(), delegate: any())

        _ = try connector.connect(to: duplicate, replacing: stored, chain: chain, urlPredicate: .ws)
        for url in ["wss://node.example.org/path?Key=Value", "wss://node.example.org/Path?Key=value"] {
            _ = try connector.connect(to: stored.updating(url), replacing: nil, chain: chain, urlPredicate: .ws)
        }
    }

    func testDirectEthereumProbeRejectsUserWebSocketWithoutTLS() throws {
        let (factory, _) = try makeFactory()
        let node = makeNode("Ws://node.example.org", order: 0, source: .user)
        let chain = makeChain(additionalNodes: [node])

        XCTAssertThrowsError(try factory.createConnection(for: node, chain: chain, delegate: nil)) { error in
            guard case .invalidNode? = error as? ConnectionFactoryError else {
                return XCTFail("Expected invalid node, received \(error)")
            }
        }
    }

    func testEthereumNormalizesOnlyTheSchemeInBothLanes() throws {
        let (factory, _) = try makeFactory()
        let remainder = "://Node.example.org/Token/AbC?Key=XyZ%2F123"
        let wss = makeNode("WsS" + remainder, order: 2, source: .user)
        let https = makeNode("HtTpS" + remainder, order: 3, source: .user)
        let remote = makeNode("ws://remote.example.org", order: 4)
        let chain = makeChain(additionalNodes: [wss, https, remote])

        XCTAssertTrue(factory.nodeUrls(for: chain, webSocket: true).contains(try XCTUnwrap(remote.getUrl())))
        for (pin, webSocket, scheme) in [(wss, true, "wss"), (https, false, "https")] {
            let expected = scheme + remainder
            let automatic = factory.nodeUrls(for: chain, webSocket: webSocket)
            XCTAssertTrue(automatic.map(\.absoluteString).contains(expected))
            XCTAssertEqual(pin.getUrl(for: KnowChainId.polkadot)?.absoluteString, pin.url)

            let manual = chain.updatingConnectionMode(for: .manual(pin))
            let urls = factory.nodeUrls(for: manual, webSocket: webSocket)
            XCTAssertEqual(urls.map(\.absoluteString), [expected])
            XCTAssertTrue(factory.nodeUrls(for: manual, webSocket: !webSocket).isEmpty)
        }
    }

    func testAutoBalanceRestoresFallbackOnRetainedNovaEngineWithoutLookup() throws {
        let (factory, route) = try makeFactory()
        let chain = makeChain()
        let nova = chain.updatingConnectionMode(for: .novaRpc)
        let fallback = try XCTUnwrap(httpsNode.getUrl())
        let socket = MockConnection()
        let poolFactory = MockConnectionFactoryProtocol()
        stub(poolFactory) { stub in
            stub.createConnection(for: any(), delegate: any()).thenReturn(socket)
            stub.updateConnection(any(), chain: any()).thenDoNothing()
            stub.createOneShotConnection(for: any()).then { try factory.createOneShotConnection(for: $0) }
            stub.updateOneShotConnection(any(), chain: any()).then { connection, chain in
                factory.updateOneShotConnection(connection, chain: chain)
            }
        }
        stub(socket.stateReporting) { stub in
            stub.state.get.thenReturn(.connected(url: route.wssUrl))
        }

        let pool = ConnectionPool(connectionFactory: poolFactory, applicationHandler: ApplicationHandler())
        _ = try pool.setupConnection(for: nova)
        let retained = try XCTUnwrap(pool.getOneShotConnection(for: nova) as? OneShotConnection)
        XCTAssertEqual(retained.urls, [route.httpsUrl])

        _ = try pool.setupConnection(for: chain)
        XCTAssertEqual(retained.urls, [route.httpsUrl, fallback])
        pool.evmRpcProxyRoutesDidChange()
        XCTAssertEqual(retained.urls, [route.httpsUrl, fallback])

        _ = try pool.setupConnection(for: nova)
        XCTAssertEqual(retained.urls, [route.httpsUrl])
        _ = try pool.setupConnection(for: chain.updatingConnectionMode(for: .manual(httpsNode)))
        XCTAssertEqual(retained.urls, [fallback])
        _ = try pool.setupConnection(for: nova)
        XCTAssertEqual(retained.urls, [route.httpsUrl])
        XCTAssertTrue(pool.getOneShotConnection(for: nova) === retained)
    }

    func testFreshOneShotLookupUsesPinnedSocketAfterProxyHTTPSWasCached() throws {
        for mode in [ChainModel.ConnectionMode.autoBalanced, .novaRpc] {
            try checkManualSwitch(from: mode)
        }
    }

    private func checkManualSwitch(from mode: ChainModel.ConnectionMode) throws {
        let (factory, route) = try makeFactory()
        let chain = makeChain()
        let manualChain = chain.updatingConnectionMode(for: .manual(wssNode))
        let pinnedUrl = try XCTUnwrap(wssNode.getUrl())

        for appliesPinBeforeLookup in [true, false] {
            let socket = MockConnection()
            var urls = factory.nodeUrls(for: chain, webSocket: true)
            XCTAssertEqual(urls.first, route.wssUrl)
            stub(socket.autobalancing) { stub in
                stub.urls.get.then { _ in urls }
                stub.changeUrls(any()).then { urls = $0 }
            }
            stub(socket.stateReporting) { stub in
                stub.state.get.then { _ in .connected(url: urls.first ?? route.wssUrl) }
            }

            let poolFactory = MockConnectionFactoryProtocol()
            stub(poolFactory) { stub in
                stub.createConnection(for: any(), delegate: any()).thenReturn(socket)
                stub.updateConnection(any(), chain: any()).then { connection, chain in
                    factory.updateConnection(connection, chain: chain)
                }
                stub.createOneShotConnection(for: any()).then { try factory.createOneShotConnection(for: $0) }
                stub.updateOneShotConnection(any(), chain: any()).then { connection, chain in
                    factory.updateOneShotConnection(connection, chain: chain)
                }
            }

            let pool = ConnectionPool(connectionFactory: poolFactory, applicationHandler: ApplicationHandler())
            _ = try pool.setupConnection(for: chain)
            let previousOneShot = try XCTUnwrap(pool.getOneShotConnection(for: chain) as? OneShotConnection)
            XCTAssertEqual(previousOneShot.urls.first, route.httpsUrl)

            let initial = chain.updatingConnectionMode(for: mode)
            _ = try pool.setupConnection(for: initial)
            let cached = try XCTUnwrap(pool.getOneShotConnection(for: initial) as? OneShotConnection)
            if mode == .novaRpc {
                XCTAssertTrue(cached === previousOneShot)
                XCTAssertEqual(cached.urls, [route.httpsUrl])
                XCTAssertEqual(socket.urls, [route.wssUrl])
            }

            if appliesPinBeforeLookup {
                _ = try pool.setupConnection(for: manualChain)
            }

            let currentOneShot = pool.getOneShotConnection(for: manualChain) as? MockConnection
            XCTAssertTrue(currentOneShot === socket)
            if !appliesPinBeforeLookup {
                _ = try pool.setupConnection(for: manualChain)
            }
            XCTAssertEqual(socket.urls, [pinnedUrl])
            XCTAssertEqual(cached.urls.first, route.httpsUrl)
            let nova = chain.updatingConnectionMode(for: .novaRpc)
            _ = try pool.setupConnection(for: nova)
            XCTAssertEqual(socket.urls, [route.wssUrl])
            let restored = try XCTUnwrap(pool.getOneShotConnection(for: nova) as? OneShotConnection)
            XCTAssertEqual(restored.urls, [route.httpsUrl])
            XCTAssertEqual(previousOneShot.urls.first, route.httpsUrl)
        }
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
        additionalNodes: [ChainNodeModel] = []
    ) -> ChainModel {
        ChainModel(
            chainId: chainId,
            parentId: nil,
            name: "Ethereum",
            assets: [],
            nodes: Set([wssNode, httpsNode] + additionalNodes),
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
            source: .remote,
            connectionMode: .autoBalanced
        )
    }

    func makeFactory() throws -> (ConnectionFactory, EvmRpcProxyRoute) {
        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://proxy.example"), generation: 1)
        let path = "/v1/erpc/evm/1"
        let route = EvmRpcProxyRoute(
            context: context,
            socketClient: MockNovaAuthSocketClientProtocol(),
            path: path,
            httpsUrl: try XCTUnwrap(URL(string: "https://proxy.example" + path)),
            wssUrl: try XCTUnwrap(URL(string: "wss://proxy.example" + path))
        )

        let routing = MockEvmRpcProxyRoutingProtocol()
        stub(routing) { stub in
            stub.route(for: equal(to: KnowChainId.ethereum)).thenReturn(route)
        }

        let factory = ConnectionFactory(logger: Logger.shared, operationQueue: OperationQueue(), proxyRouting: routing)
        return (factory, route)
    }
}

private final class NodeConnector: NetworkNodeConnectingTrait {
    let chainRegistry: ChainRegistryProtocol
    let connectionFactory: ConnectionFactoryProtocol

    init(factory: ConnectionFactoryProtocol, chain: ChainModel) {
        chainRegistry = MockChainRegistryProtocol().applyDefault(for: [chain])
        connectionFactory = factory
    }

    func webSocketDidSwitchURL(_: AnyObject, newUrl _: URL) {}

    func webSocketDidChangeState(_: AnyObject, from _: WebSocketEngine.State, to _: WebSocketEngine.State) {}
}

extension ConnectionFactoryTests {
    func testNetworkDetailsSelectionWhenNovaRouteArrives() throws {
        let nova = try makeFactory().1.node
        let custom = makeNode("wss://custom.example", order: 2, source: .user)
        let chain = makeChain(additionalNodes: [custom])
        let factory = NetworkDetailsViewModelFactory(
            localizationManager: LocalizationManager.shared,
            networkViewModelFactory: NetworkViewModelFactory()
        )

        func rows(
            _ network: ChainModel,
            route: ChainNodeModel?,
            activeURL: URL? = nil
        ) -> [NetworkDetailsViewLayout.NodeModel] {
            let snapshot = NetworkDetailsNodes(chain: network, novaNode: route, activeURL: activeURL)
            let ids = snapshot.nodes.reduce(into: [String: UUID]()) { $0[$1.url] = UUID() }
            let model = factory.createViewModel(
                for: network,
                nodes: snapshot,
                nodesIds: ids,
                connectionStates: [:],
                onTapEdit: { _ in },
                onTapMore: { _ in }
            )

            return model.sections.flatMap(\.rows).compactMap { row in
                guard case let .node(node) = row else { return nil }
                return node
            }
        }

        let socket = try XCTUnwrap(wssNode.getUrl())
        XCTAssertFalse(rows(chain, route: nil).contains(where: \.selected))
        let automatic = rows(chain, route: nova)
        XCTAssertEqual(automatic.filter { !$0.custom }.map(\.name), [nova.name, wssNode.name])
        XCTAssertEqual(automatic.filter(\.selected).map(\.name), [nova.name])
        XCTAssertFalse(automatic.contains(where: \.dimmed))
        let pooled = rows(chain, route: nova, activeURL: socket)
        XCTAssertEqual(pooled.filter(\.selected).map(\.name), [wssNode.name])

        let manual = chain.updatingConnectionMode(for: .manual(custom))
        let pinned = rows(manual, route: nova, activeURL: socket)
        XCTAssertEqual(pinned.filter(\.selected).map(\.name), [custom.name])
        XCTAssertFalse(pinned.contains(where: \.dimmed))

        let reselected = chain.updatingConnectionMode(for: .novaRpc)
        let recovering = rows(reselected, route: nil, activeURL: socket)
        XCTAssertEqual(recovering.filter(\.selected).map(\.name), [wssNode.name])
        let restored = rows(reselected, route: nova, activeURL: socket)
        XCTAssertEqual(restored.filter(\.selected).map(\.name), [nova.name])

        let disabled = rows(reselected.updatingSyncMode(for: .disabled), route: nova)
        XCTAssertFalse(disabled.contains(where: \.selected))
        XCTAssertTrue(disabled.allSatisfy(\.dimmed))
        XCTAssertEqual(rows(reselected, route: nova).filter(\.selected).map(\.name), [nova.name])
    }

    func testAutoBalancePinUsesActiveEndpointEvenWhenRowsAreDimmed() throws {
        let chain = makeChain()
        let nova = try makeFactory().1.node
        let socket = try XCTUnwrap(wssNode.getUrl())
        let pending = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: nil)
        XCTAssertTrue(pending.canSelect(wssNode))

        let pooled = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: socket)
        XCTAssertEqual(pooled.selectedNode, wssNode)
        XCTAssertFalse(pooled.canSelect(wssNode))
        XCTAssertEqual(pooled.connectionMode(for: wssNode), .manual(wssNode))

        let published = NetworkDetailsNodes(chain: chain, novaNode: nova, activeURL: nil)
        XCTAssertEqual(published.selectedNode, nova)
        XCTAssertEqual(published.connectionMode(for: nova), .novaRpc)
        XCTAssertNil(pooled.connectionMode(for: nova))

        let unknown = try XCTUnwrap(URL(string: "wss://gone.example"))
        XCTAssertNil(NetworkDetailsNodes(chain: chain, novaNode: nova, activeURL: unknown).selectedNode)
    }

    func testProxyChainRestrictsInsecureNodesToUserManagement() throws {
        let user = makeNode("WS://user.example", order: 2, source: .user)
        let remote = makeNode("ws://user.example", order: 1)
        let chain = makeChain(additionalNodes: [remote, user]).updatingConnectionMode(for: .manual(user))
        let socket = try XCTUnwrap(wssNode.getUrl())
        let snapshot = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: socket)

        XCTAssertEqual(snapshot.nodes, [wssNode, user])
        XCTAssertEqual(snapshot.monitorableNodes, [socket: wssNode])
        XCTAssertTrue(snapshot.allowsDeletion)
        XCTAssertNil(snapshot.selectedNode)
        XCTAssertTrue(snapshot.isManagementOnly(user))
        XCTAssertFalse(snapshot.isManagementOnly(wssNode))
        XCTAssertFalse(snapshot.canSelect(user))
        XCTAssertNil(snapshot.connectionMode(for: user))
        XCTAssertNil(snapshot.connectionMode(for: remote))
        XCTAssertNil(snapshot.connectionMode(for: httpsNode))
    }

    func testManualPinResolvesLatestMemberAndRejectsRemovedNode() {
        let stale = wssNode.updatingOrder(7)
        let chain = makeChain().updatingConnectionMode(for: .manual(stale))
        let current = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: nil)
        XCTAssertEqual(current.selectedNode, wssNode)
        XCTAssertEqual(current.connectionMode(for: stale), .manual(wssNode))

        let removed = NetworkDetailsNodes(chain: chain.removing(node: wssNode), novaNode: nil, activeURL: nil)
        XCTAssertNil(removed.selectedNode)
        XCTAssertNil(removed.connectionMode(for: stale))
        XCTAssertFalse(removed.canSelect(stale))
    }

    func testDisabledCustomNetworkKeepsOnlyConfiguredEditTarget() throws {
        let custom = makeNode("wss://custom.example", order: 2, source: .user)
        let chain = makeChain(chainId: "custom", additionalNodes: [custom])
            .byChanging(source: .user)
            .updatingSyncMode(for: .disabled)
        let socket = try XCTUnwrap(wssNode.getUrl())
        let automatic = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: socket)
        XCTAssertNil(automatic.editNode)

        let sole = chain.removing(node: wssNode).removing(node: httpsNode)
        let manual = chain.updatingConnectionMode(for: .manual(custom.updatingOrder(7)))
        for network in [sole, manual] {
            let snapshot = NetworkDetailsNodes(chain: network, novaNode: nil, activeURL: socket)
            XCTAssertEqual(snapshot.editNode, custom)
            XCTAssertNil(snapshot.selectedNode)
            XCTAssertTrue(snapshot.monitorableNodes.isEmpty)
            XCTAssertNil(snapshot.connectionMode(for: custom))
        }

        let enabled = chain.updatingSyncMode(for: .full)
        XCTAssertEqual(NetworkDetailsNodes(chain: enabled, novaNode: nil, activeURL: socket).editNode, wssNode)
    }

    func testLateNovaRouteDisplaysExistingManualPinWithoutAllowingShadowedPins() throws {
        let route = try makeFactory().1
        let custom = makeNode(route.node.url, order: 2, source: .user)
        let chain = makeChain(additionalNodes: [custom]).updatingConnectionMode(for: .manual(custom))
        let before = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: nil)
        XCTAssertEqual(before.selectedNode, custom)
        XCTAssertEqual(before.connectionMode(for: custom), .manual(custom))

        let published = NetworkDetailsNodes(chain: chain, novaNode: route.node, activeURL: nil)
        XCTAssertEqual(published.selectedNode, route.node)
        XCTAssertEqual(published.editNode, custom)
        XCTAssertNil(published.connectionMode(for: custom))
        XCTAssertEqual(published.connectionMode(for: route.node), .novaRpc)

        let removed = chain.removing(node: custom)
        let stale = NetworkDetailsNodes(chain: removed, novaNode: route.node, activeURL: route.wssUrl)
        XCTAssertNil(stale.selectedNode)
        XCTAssertNil(stale.editNode)
    }

    func testNovaReplacesConfiguredEndpointAndDoesNotCountTowardDeletion() throws {
        let route = try makeFactory().1
        let alias = makeNode("WSS://proxy.example/v1/erpc/evm/1", order: 2, source: .user)
        let duplicate = makeNode(route.node.url, order: 3)
        let chain = makeChain(additionalNodes: [alias, duplicate])
        let snapshot = NetworkDetailsNodes(chain: chain, novaNode: route.node, activeURL: route.wssUrl)

        XCTAssertEqual(snapshot.nodes, [route.node, wssNode])
        XCTAssertEqual(snapshot.monitorableNodes[route.wssUrl], route.node)
        XCTAssertFalse(snapshot.allowsDeletion)
        XCTAssertNil(snapshot.connectionMode(for: alias))
        XCTAssertNil(snapshot.connectionMode(for: duplicate))

        let disabled = NetworkDetailsNodes(
            chain: chain.updatingSyncMode(for: .disabled),
            novaNode: route.node,
            activeURL: route.wssUrl
        )
        XCTAssertEqual(disabled.nodes, snapshot.nodes)
        XCTAssertTrue(disabled.monitorableNodes.isEmpty)
        XCTAssertNil(disabled.selectedNode)
        XCTAssertFalse(disabled.canSelect(route.node))
        XCTAssertNil(disabled.connectionMode(for: wssNode))
    }

    func testOrdinaryChainAllowsCleartextAndDimsAutomaticRows() throws {
        let single = makeChain(chainId: KnowChainId.polkadot)
        let initial = NetworkDetailsNodes(chain: single, novaNode: nil, activeURL: nil)
        XCTAssertEqual(initial.selectedNode, wssNode)
        XCTAssertFalse(initial.canSelect(wssNode))

        let user = makeNode("ws://user.example", order: 2, source: .user)
        let chain = single.adding(nodes: [user])
        let socket = try XCTUnwrap(user.getUrl())
        let pooled = NetworkDetailsNodes(chain: chain, novaNode: nil, activeURL: socket)
        XCTAssertEqual(pooled.selectedNode, user)
        XCTAssertEqual(pooled.monitorableNodes[socket], user)
        XCTAssertFalse(pooled.isManagementOnly(user))
        XCTAssertFalse(pooled.canSelect(user))
        XCTAssertEqual(pooled.connectionMode(for: user), .manual(user))

        let manual = chain.updatingConnectionMode(for: .manual(wssNode))
        let pinned = NetworkDetailsNodes(chain: manual, novaNode: nil, activeURL: socket)
        XCTAssertTrue(pinned.canSelect(user))
        XCTAssertEqual(pinned.selectedNode, wssNode)
    }
}
