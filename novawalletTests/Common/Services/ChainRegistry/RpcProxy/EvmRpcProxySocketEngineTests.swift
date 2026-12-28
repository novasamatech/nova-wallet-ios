import Cuckoo
import NovaAuth
import Operation_iOS
import Starscream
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
    private let subscription = #"{"jsonrpc":"2.0","id":1,"method":"eth_subscribe","params":["newHeads"]}"#
    private let notification = """
    {"jsonrpc":"2.0","method":"eth_subscription","params":{"subscription":"0x1","result":{"number":"0x2"}}}
    """
    private let received = XCTestExpectation(description: "New head received")
    private var deliverEvents: (() -> Void)?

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
                    self?.prepareEvents(on: queue, handler: handler)
                }
            }

            when(stub.send(equal(to: NovaAuthSocketMessage.text(subscription)), completion: any())).then { _, completion in
                completion(nil)
            }

            when(stub.sendPing(completion: any())).then { completion in
                completion(URLError(.networkConnectionLost))
            }

            when(stub.close(code: any())).thenDoNothing()
        }
    }

    private func prepareEvents(on queue: DispatchQueue, handler: @escaping (NovaAuthSocketEvent) -> Void) {
        deliverEvents = { [notification, terminalError, eventsDrained] in
            queue.async {
                handler(.message(.text(notification)))
                handler(.failed(terminalError))
                handler(.message(.text("stale")))
                handler(.closed(code: 1000, reason: nil))
                DispatchQueue.main.async { eventsDrained.fulfill() }
            }
        }
    }

    private func observe(_ socket: WebSocket) {
        socket.onEvent = { [unowned self] event in
            switch event {
            case let .connected(headers):
                XCTAssertTrue(headers.isEmpty)
                connectionCount += 1
                connected.fulfill()
            case let .text(frame):
                XCTAssertEqual(frame, notification)
                received.fulfill()
            case let .error(error):
                errorCount += 1
                XCTAssertEqual((error as? URLError)?.code, terminalError.code)
                terminal.fulfill()
            default:
                XCTFail("Unexpected event: \(event)")
            }
        }
    }

    func testReconnectRejectsStaleEventsAndForwardsSubscriptionAndPing() throws {
        stubSockets()
        let queue = OperationQueue()
        queue.isSuspended = true
        defer { queue.isSuspended = false }

        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://infra.test"), generation: 0)
        let route = try EvmRpcProxyRoute(context: context, socketClient: client, path: "/v1/erpc/evm/1")
        let engine = EvmRpcProxySocketEngine(request: route.socketRequest, client: client, operationQueue: queue)
        let socket = WebSocket(request: URLRequest(url: route.wssUrl), engine: engine)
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

        let sent = expectation(description: "Subscription sent")
        socket.write(stringData: Data(subscription.utf8)) { sent.fulfill() }
        let pingCompleted = expectation(description: "Ping completion called")
        socket.write(ping: Data()) { pingCompleted.fulfill() }
        wait(for: [sent, pingCompleted], timeout: 2)
        verify(currentSocket, times(1)).send(equal(to: NovaAuthSocketMessage.text(subscription)), completion: any())
        verify(currentSocket, times(1)).sendPing(completion: any())

        try XCTUnwrap(deliverEvents)()
        wait(for: [received, terminal, eventsDrained], timeout: 2, enforceOrder: true)
        verify(client, times(2)).createSocketWrapper(for: any())
        XCTAssertEqual(connectionCount, 1)
        XCTAssertEqual(errorCount, 1)
    }
}
