import XCTest
@testable import novawallet
import Cuckoo
import Operation_iOS
import SubstrateSdk

final class NetworkNodeMonitorTests: XCTestCase {
    private let chain = ChainModelGenerator.generate(count: 1)[0]
    private var node: ChainNodeModel { chain.nodes.first! }
    private var url: URL { URL(string: node.url)! }
    private let queue = OperationQueue()
    private let pingFactory = PingFactory()
    private var connections: [MockConnection] = []
    private var socketDelegate: WebSocketEngineDelegate?
    private var states: [NetworkNodeConnectionState] = []
    private var pingReceived: XCTestExpectation?
    private var lastNode: ChainNodeModel?

    override func tearDown() {
        socketDelegate = nil
        queue.cancelAllOperations()
        queue.isSuspended = false
        super.tearDown()
    }

    func testDisabledAndEmptyUpdatesRemoveProbes() throws {
        let monitor = makeMonitor()
        let disabled = chain.updatingSyncMode(for: .disabled)
        let snapshot = NetworkDetailsNodes(chain: disabled, novaNode: nil, activeURL: nil)
        monitor.update(chain: disabled, nodes: snapshot.monitorableNodes, novaURL: nil)
        XCTAssertTrue(connections.isEmpty)

        monitor.update(chain: chain, nodes: [url: node], novaURL: nil)
        let connection = try XCTUnwrap(connections.first)
        try send(.connected(url: url), from: connection)
        let ping = try XCTUnwrap(pingFactory.operations.first)

        monitor.update(chain: disabled, nodes: snapshot.monitorableNodes, novaURL: nil)
        XCTAssertTrue(ping.isCancelled)
        try send(.connecting(url: url), from: connection)
        XCTAssertTrue(states.isEmpty)

        monitor.update(chain: chain, nodes: [url: node], novaURL: nil)
        XCTAssertEqual(connections.count, 2)
        monitor.update(chain: chain, nodes: [:], novaURL: nil)
        try send(.connected(url: url), from: XCTUnwrap(connections.last))
        XCTAssertEqual(pingFactory.operations.count, 1)
    }

    func testNovaReplacementIgnoresOldConnectionAtSameURL() throws {
        let monitor = makeMonitor()
        monitor.update(chain: chain, nodes: [url: node], novaURL: nil)
        let old = try XCTUnwrap(connections.first)
        try send(.connected(url: url), from: old)
        let ping = try XCTUnwrap(pingFactory.operations.first)

        let nova = node.updating(nil, "Nova")
        monitor.update(chain: chain, nodes: [url: nova], novaURL: url)
        XCTAssertTrue(ping.isCancelled)
        XCTAssertEqual(connections.count, 2)

        try send(.connecting(url: url), from: old)
        try send(.connected(url: url), from: old)
        XCTAssertTrue(states.isEmpty)
        XCTAssertEqual(pingFactory.operations.count, 1)
        try send(.connecting(url: url), from: XCTUnwrap(connections.last))
        XCTAssertEqual(states, [.connecting])
        XCTAssertEqual(lastNode, nova)
    }

    func testPingUsesLatestNodeAndSelectionChangeDoesNotRepeatIt() throws {
        let monitor = makeMonitor()
        monitor.update(chain: chain, nodes: [url: node], novaURL: nil)
        try send(.connected(url: url), from: XCTUnwrap(connections.first))

        let renamed = node.updating(nil, "Renamed")
        monitor.update(chain: chain, nodes: [url: renamed], novaURL: nil)
        let received = expectation(description: "Ping delivered")
        pingReceived = received
        queue.isSuspended = false
        wait(for: [received], timeout: 1)
        XCTAssertEqual(states, [.pinged(42)])
        XCTAssertEqual(lastNode, renamed)

        let pinned = chain.updatingConnectionMode(for: .manual(renamed))
        monitor.update(chain: pinned, nodes: [url: renamed], novaURL: nil)
        XCTAssertEqual(connections.count, 1)
        XCTAssertEqual(pingFactory.operations.count, 1)
    }

    func testRepeatedUpdateKeepsProbeAndStopCancelsPing() throws {
        let monitor = makeMonitor()
        monitor.update(chain: chain, nodes: [url: node], novaURL: url)
        let connection = try XCTUnwrap(connections.first)
        try send(.connected(url: url), from: connection)
        let ping = try XCTUnwrap(pingFactory.operations.first)

        monitor.update(chain: chain, nodes: [url: node], novaURL: url)
        XCTAssertEqual(connections.count, 1)
        XCTAssertEqual(pingFactory.operations.count, 1)
        XCTAssertFalse(ping.isCancelled)

        monitor.stop()
        XCTAssertTrue(ping.isCancelled)
        try send(.connected(url: url), from: connection)
        XCTAssertEqual(pingFactory.operations.count, 1)
    }

    private func makeMonitor() -> NetworkNodeMonitor {
        queue.isSuspended = true
        let factory = MockConnectionFactoryProtocol()
        stub(factory) { factory in
            factory.createConnection(for: any(), chain: any(), delegate: any()).then { [unowned self] _, _, delegate in
                let connection = MockConnection()
                let address = url
                stub(connection.autobalancing) { $0.urls.get.thenReturn([address]) }
                stub(connection.stateReporting) { $0.state.get.thenReturn(.connected(url: address)) }
                connections.append(connection)
                socketDelegate = delegate
                return connection
            }
        }

        let monitor = NetworkNodeMonitor(
            connectionFactory: factory,
            nodePingOperationFactory: pingFactory,
            operationQueue: queue
        )
        monitor.delegate = self
        return monitor
    }

    private func send(_ state: WebSocketEngine.State, from connection: MockConnection) throws {
        let delegate = try XCTUnwrap(socketDelegate)
        delegate.webSocketDidChangeState(connection, from: .notConnected(url: nil), to: state)
        let drained = expectation(description: "Socket callback processed")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}

extension NetworkNodeMonitorTests: NetworkNodeMonitorDelegate {
    func didReceive(_ state: NetworkNodeConnectionState, for node: ChainNodeModel) {
        lastNode = node
        states.append(state)
        if case .pinged = state {
            pingReceived?.fulfill()
        }
    }
}

private final class PingFactory: NodePingOperationFactoryProtocol {
    private(set) var operations: [ClosureOperation<Int>] = []

    func createWrapper(for _: ChainModel, connection _: ChainConnection) -> CompoundOperationWrapper<Int> {
        let operation = ClosureOperation { 42 }
        operations.append(operation)
        return CompoundOperationWrapper(targetOperation: operation)
    }
}
