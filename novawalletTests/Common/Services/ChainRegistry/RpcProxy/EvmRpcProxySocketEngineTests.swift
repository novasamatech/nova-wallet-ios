import Cuckoo
import NovaAuth
import Operation_iOS
import Starscream
import SubstrateSdk
import XCTest
@testable import novawallet

final class EvmRpcProxySocketEngineTests: XCTestCase {
    private let client = MockNovaAuthSocketClientProtocol()
    private let staleSocket = MockNovaAuthSocketProtocol()
    private let currentSocket = MockNovaAuthSocketProtocol()
    private let staleClosed = XCTestExpectation(description: "Late socket closed with 1001")
    private let connected = XCTestExpectation(description: "Fresh socket connected")
    private let terminal = XCTestExpectation(description: "Single terminal error delivered")
    private let eventsDrained = XCTestExpectation(description: "Events drained after terminal failure")
    private let terminalError = URLError(.notConnectedToInternet)
    private var deliverTerminal: (() -> Void)?

    private var connectionCount = 0
    private var errorCount = 0

    private func stubSockets() {
        stub(staleSocket) { stub in
            when(stub.close(code: equal(to: 1001))).then { [staleClosed] _ in staleClosed.fulfill() }
        }

        stub(client) { stub in
            when(stub.createSocketWrapper(for: any())).thenReturn(
                .createWithResult(.opened(staleSocket)),
                .createWithResult(.opened(currentSocket))
            )
        }

        stub(currentSocket) { stub in
            when(stub.startReceiving(on: any(), handler: any())).then { [weak self] queue, handler in
                DispatchQueue.main.async { [weak self] in
                    self?.prepareTerminal(on: queue, handler: handler)
                }
            }

            when(stub.sendPing(completion: any())).then { completion in
                completion(URLError(.networkConnectionLost))
            }

            when(stub.close(code: any())).thenDoNothing()
        }
    }

    private func prepareTerminal(on queue: DispatchQueue, handler: @escaping (NovaAuthSocketEvent) -> Void) {
        deliverTerminal = { [terminalError, eventsDrained] in
            queue.async {
                handler(.failed(terminalError))
                DispatchQueue.main.async { eventsDrained.fulfill() }
            }
        }
    }

    private func observe(_ socket: WebSocket) {
        socket.onEvent = { [unowned self] event in
            switch event {
            case .connected:
                connectionCount += 1
                connected.fulfill()
            case let .error(error):
                errorCount += 1
                XCTAssertEqual((error as? URLError)?.code, terminalError.code)
                terminal.fulfill()
            default:
                XCTFail("Unexpected event: \(event)")
            }
        }
    }

    func testStaleConnectIsSuperseded() throws {
        stubSockets()
        let queue = OperationQueue()
        queue.isSuspended = true
        defer { queue.isSuspended = false }

        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://infra.test"), generation: 0)
        let path = "/v1/erpc/evm/1"
        let engine = EvmRpcProxySocketEngine(context: context, client: client, path: path, operationQueue: queue)
        let url = try XCTUnwrap(URL(string: "wss://infra.test\(path)"))
        let socket = WebSocket(request: URLRequest(url: url), engine: engine)
        socket.callbackQueue = .main

        observe(socket)
        socket.connect()
        socket.forceDisconnect()
        queue.isSuspended = false
        wait(for: [staleClosed], timeout: 2)
        XCTAssertEqual(connectionCount, 0)
        XCTAssertEqual(errorCount, 0)
        verify(staleSocket, times(1)).close(code: equal(to: 1001))

        socket.connect()
        wait(for: [connected], timeout: 2)
        XCTAssertEqual(connectionCount, 1)
        XCTAssertEqual(errorCount, 0)

        let pingCompleted = expectation(description: "Ping completion called")
        socket.write(ping: Data()) { pingCompleted.fulfill() }
        try XCTUnwrap(deliverTerminal)()
        wait(for: [pingCompleted, terminal, eventsDrained], timeout: 2)
        XCTAssertEqual(connectionCount, 1)
        XCTAssertEqual(errorCount, 1)
    }
}

final class NodePingOperationTests: XCTestCase {
    private typealias BalanceCallback = (Result<String, Error>) -> Void
    private typealias StorageCallback = (Result<[StorageUpdate], Error>) -> Void

    private let queue = OperationQueue()
    private var reply: ((Bool) -> Void)?
    private var started: XCTestExpectation?

    func testBalanceTimeoutAndReplacement() throws {
        try checkReplacement(isEthereum: true)
    }

    func testStorageTimeoutAndReplacement() throws {
        try checkReplacement(isEthereum: false)
    }

    private func stubRequests(_ connection: MockConnection) {
        stub(connection.internalConnection) { stub in
            when(
                stub.callMethod(
                    equal(to: EvmBalanceMessage.method),
                    params: any(EvmBalanceMessage.Params.self),
                    options: any(),
                    completion: any()
                )
            ).then { [weak self] (_, _, _, completion: BalanceCallback?) in
                self?.reply = { completion?($0 ? .success("0x1") : .failure(JSONRPCEngineError.clientCancelled)) }
                self?.started?.fulfill()
                return 42
            }

            when(
                stub.callMethod(
                    equal(to: RPCMethod.queryStorageAt),
                    params: any(StorageQuery.self),
                    options: any(),
                    completion: any()
                )
            ).then { [weak self] (_, _, _, completion: StorageCallback?) in
                self?.reply = { completion?($0 ? .success([]) : .failure(JSONRPCEngineError.clientCancelled)) }
                self?.started?.fulfill()
                return 42
            }

            when(stub.cancelForIdentifiers(equal(to: [42]))).thenDoNothing()
        }
    }

    private func checkReplacement(isEthereum: Bool) throws {
        let chain = ChainModelGenerator.generateChain(
            generatingAssets: 1,
            addressPrefix: 0,
            hasSubstrateRuntime: !isEthereum,
            isEthereumBased: isEthereum
        )
        var socket: MockConnection? = MockConnection()
        weak var released = socket
        stubRequests(try XCTUnwrap(socket))

        func start(timeout: TimeInterval) throws -> (BaseOperation<Int>, XCTestExpectation) {
            let request = expectation(description: "Ping started")
            started = request
            let finished = expectation(description: "Ping finished")
            let operation = NodePingOperationFactory(timeout: timeout)
                .createWrapper(for: chain, connection: try XCTUnwrap(socket)).targetOperation
            operation.completionBlock = { finished.fulfill() }
            queue.addOperation(operation)
            wait(for: [request], timeout: 2)
            return (operation, finished)
        }

        let (expired, timeout) = try start(timeout: 0)
        wait(for: [timeout], timeout: 2)
        XCTAssertThrowsError(try expired.extractNoCancellableResultData()) { error in
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }

        let late = try XCTUnwrap(reply)
        late(false)
        let returned = expectation(description: "Cancellation returned after timeout")
        DispatchQueue.global().async {
            expired.cancel()
            returned.fulfill()
        }
        wait(for: [returned], timeout: 2)

        let (pending, stopped) = try start(timeout: 60)
        let cancelled = try XCTUnwrap(reply)
        pending.cancel()
        wait(for: [stopped], timeout: 2)

        let engine = try XCTUnwrap(socket?.internalConnection)
        verify(engine, times(2)).cancelForIdentifiers(equal(to: [42]))

        let (dropped, releasedId) = try start(timeout: 60)
        let discarded = expectation(description: "SDK dropped the callback before reusing ID 42")
        NodePingOperation.queue.async { [weak self] in
            clearInvocations(engine)
            self?.reply = nil
            discarded.fulfill()
        }
        wait(for: [discarded], timeout: 2)

        let (replacement, finished) = try start(timeout: 60)
        dropped.cancel()
        wait(for: [releasedId], timeout: 2)
        verify(engine, never()).cancelForIdentifiers(any())
        XCTAssertFalse(replacement.isFinished)

        cancelled(false)
        try XCTUnwrap(reply)(true)
        wait(for: [finished], timeout: 2)
        XCTAssertNoThrow(try replacement.extractNoCancellableResultData())

        socket = nil
        XCTAssertNil(released)
    }
}
