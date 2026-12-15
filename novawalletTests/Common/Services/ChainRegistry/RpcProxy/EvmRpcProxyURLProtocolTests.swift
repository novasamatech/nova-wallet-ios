import XCTest
import Cuckoo
import NovaAuth
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmRpcProxyURLProtocolTests: XCTestCase {
    private struct RPCRequest: Decodable {
        let jsonrpc: String
        let method: String
        let id: UInt16
        let params: [String]
    }

    private let operationQueue = OperationQueue()
    private let origin = "https://infra.test"
    private let path = "/v1/erpc/evm/1"

    override func tearDown() {
        EvmRpcProxyURLProtocol.install(endpoint: nil, operationQueue: operationQueue)
        super.tearDown()
    }

    func testHTTPEngineRequestGoesThroughNovaAuth() throws {
        try warmSharedSession()
        let url = try XCTUnwrap(URL(string: origin + path))
        let engine = try XCTUnwrap(HTTPEngine(
            urls: [url],
            operationQueue: operationQueue,
            customNodeSwitcher: JSONRRPCodeNodeSwitcher(codes: ConnectionNodeSwitchCode.allCodes),
            timeout: 15
        ))

        try assertRPC(using: engine, url: url, method: "eth_blockNumber", params: [])
        try assertRequestMatching(url: url)

        for code in [-32603, -32015] {
            let error = JSONRPCError(message: "Upstream error", code: code, data: "0xdeadbeef")
            try assertRPC(using: engine, url: url, method: "eth_blockNumber", params: [], error: error)
            try assertRPC(
                using: engine,
                url: url,
                method: EthereumMethod.sendRawTransaction.rawValue,
                params: ["0x01"],
                error: error
            )
        }
    }

    func testStopDuringSubmissionCancelsWithoutDelivery() throws {
        try assertCancellationDuringSubmission(stop: true)
    }

    func testDeadlineDuringSubmissionDeliversOneTimeout() throws {
        try assertCancellationDuringSubmission(stop: false)
    }

    func testFailureNeverSurfacesAsCancelled() throws {
        let authClient = MockNovaAuthClientProtocol()
        stub(authClient) { stub in
            when(stub.createResponseWrapper(for: any(), beforeSend: any()))
                .thenReturn(.createWithError(NovaAuthError.cancelled))
        }
        try install(authClient)

        let url = try XCTUnwrap(URL(string: origin + path))
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)

        let completed = expectation(description: "Shared session receives the mapped error")
        let task = URLSession.shared.dataTask(with: request) { _, _, error in
            XCTAssertEqual((error as? URLError)?.code, .cannotConnectToHost)
            completed.fulfill()
        }
        task.resume()
        defer { task.cancel() }

        wait(for: [completed], timeout: 5)
        verify(authClient, times(1)).createResponseWrapper(for: any(), beforeSend: any())
    }
}

private extension EvmRpcProxyURLProtocolTests {
    func assertCancellationDuringSubmission(stop: Bool) throws {
        let queue = SubmissionQueue()
        let wrapper = CompoundOperationWrapper<NovaAuthResponse>.createWithError(NovaAuthError.cancelled)
        let target = wrapper.targetOperation
        let authClient = MockNovaAuthClientProtocol()
        stub(authClient) { stub in
            when(stub.createResponseWrapper(for: any(), beforeSend: any())).thenReturn(wrapper)
        }
        try install(authClient, queue: queue)

        let client = TimeoutClient()
        client.timeout.isInverted = stop
        client.timeout.assertForOverFulfill = true
        let url = try XCTUnwrap(URL(string: origin + path))
        let budget: TimeInterval = 0.5
        var request = URLRequest(url: url, timeoutInterval: stop ? 15 : budget)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        let bridge = EvmRpcProxyURLProtocol(request: request, cachedResponse: nil, client: client)
        bridge.startLoading()
        defer {
            queue.release.signal()
            queue.isSuspended = false
        }
        wait(for: [queue.entered], timeout: 3)

        if stop {
            let stopping = expectation(description: "Stop races submission")
            DispatchQueue.global().async {
                stopping.fulfill()
                bridge.stopLoading()
            }
            wait(for: [stopping], timeout: 2)
        }

        // Keep Foundation admission gated across the stop attempt or the full request budget.
        let premature = XCTKVOExpectation(keyPath: "isFinished", object: target, expectedValue: true)
        premature.isInverted = true
        wait(for: [premature], timeout: stop ? 0.1 : budget * 2)
        queue.release.signal()
        wait(for: [queue.submitted, queue.completed], timeout: 3)
        XCTAssertTrue(target.isCancelled)
        XCTAssertTrue(target.isFinished)
        wait(for: [client.timeout], timeout: stop ? 0.2 : 3)
        bridge.stopLoading()
    }

    func warmSharedSession() throws {
        let url = try XCTUnwrap(URL(string: "data:text/plain,warmup"))
        let completed = expectation(description: "Shared session completes a request before bridge registration")
        let task = URLSession.shared.dataTask(with: url) { data, _, error in
            XCTAssertNil(error)
            XCTAssertEqual(data, Data("warmup".utf8))
            completed.fulfill()
        }
        task.resume()
        defer { task.cancel() }
        wait(for: [completed], timeout: 5)
    }

    func install(_ authClient: MockNovaAuthClientProtocol, queue: OperationQueue? = nil) throws {
        let context = try NovaAuthContext(origin: NovaAuthOrigin(origin), generation: 0)
        let endpoint = NovaAuthEndpoint(context: context, client: authClient)
        EvmRpcProxyURLProtocol.install(endpoint: endpoint, operationQueue: queue ?? operationQueue)
    }

    func assertRPC(
        using engine: HTTPEngine,
        url: URL,
        method: String,
        params: [String],
        error: JSONRPCError? = nil
    ) throws {
        let authClient = MockNovaAuthClientProtocol()
        stub(authClient) { stub in
            when(stub.createResponseWrapper(for: any(), beforeSend: any())).then { request, beforeSend in
                do {
                    try beforeSend()
                    XCTAssertEqual(request.method, .post)
                    XCTAssertEqual(request.path, self.path)
                    XCTAssertEqual(request.intent, .background)
                    XCTAssertEqual(request.contentType, HttpContentType.json.rawValue)
                    XCTAssertTrue(request.queryItems.isEmpty)
                    let payload = try JSONDecoder().decode(RPCRequest.self, from: XCTUnwrap(request.body))
                    XCTAssertEqual(payload.jsonrpc, "2.0")
                    XCTAssertEqual(payload.method, method)
                    XCTAssertEqual(payload.params, params)
                    return .createWithResult(try self.reply(to: payload, url: url, error: error))
                } catch {
                    return .createWithError(error)
                }
            }
        }
        try install(authClient)

        let completed = expectation(description: "\(method) delivers its JSON-RPC response")
        let identifier = try engine.callMethod(method, params: params) { (result: Result<String, Error>) in
            if let error {
                guard case let .failure(received as JSONRPCError) = result else {
                    XCTFail("Expected JSON-RPC error \(error.code), received \(result)")
                    completed.fulfill()
                    return
                }
                XCTAssertEqual(received.code, error.code)
                XCTAssertEqual(received.message, error.message)
                XCTAssertEqual(received.data, error.data)
            } else {
                XCTAssertEqual(try? result.get(), "0x42")
            }
            completed.fulfill()
        }
        defer { engine.cancelForIdentifiers([identifier]) }

        wait(for: [completed], timeout: 5)
        verify(authClient, times(1)).createResponseWrapper(for: any(), beforeSend: any())
    }

    private func reply(to request: RPCRequest, url: URL, error: JSONRPCError?) throws -> NovaAuthResponse {
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": request.id]
        if let error {
            var fields: [String: Any] = ["code": error.code, "message": error.message]
            fields["data"] = error.data
            reply["error"] = fields
        } else {
            reply["result"] = "0x42"
        }

        let response = try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ))
        return NovaAuthResponse(response: response, body: try JSONSerialization.data(withJSONObject: reply))
    }

    func assertRequestMatching(url: URL) throws {
        var request = URLRequest(url: url)
        request.httpMethod = HttpMethod.post.rawValue
        XCTAssertTrue(EvmRpcProxyURLProtocol.canInit(with: request))
        request.httpMethod = "POST"
        XCTAssertTrue(EvmRpcProxyURLProtocol.canInit(with: request))

        for lookalike in [
            "https://infra.test/v1/erpc/evm/10",
            "https://infra.test/v1/erpc/evm/%31",
            "https://infra.test/v1/erpc/evm/1%3Fa",
            "https://infra.test/v1/erpc/evm/1?",
            "https://infra.test/v1/erpc/evm/1#",
            "https://infra.test:443/v1/erpc/evm/1",
            "https://other.infra.test/v1/erpc/evm/1",
            "http://infra.test/v1/erpc/evm/1"
        ] {
            request.url = try XCTUnwrap(URL(string: lookalike))
            XCTAssertFalse(EvmRpcProxyURLProtocol.canInit(with: request), lookalike)
        }

        request.url = try XCTUnwrap(URL(string: "https://INFRA.TEST" + path))
        XCTAssertTrue(EvmRpcProxyURLProtocol.canInit(with: request))

        request.httpMethod = "GET"
        XCTAssertFalse(EvmRpcProxyURLProtocol.canInit(with: request))
        request.httpMethod = "POST"
        request.setValue("test", forHTTPHeaderField: "authorization")
        XCTAssertFalse(EvmRpcProxyURLProtocol.canInit(with: request))
    }
}

private final class SubmissionQueue: OperationQueue, @unchecked Sendable {
    let entered = XCTestExpectation(description: "Waiter ready for submission")
    let submitted = XCTestExpectation(description: "Foundation accepted the waiter")
    let completed = XCTestExpectation(description: "Bridge processed waiter completion")
    let release = DispatchSemaphore(value: 0)

    override func addOperations(_ ops: [Operation], waitUntilFinished wait: Bool) {
        guard let waiter = ops.first as? BaseOperation<NovaAuthResponse> else {
            super.addOperations(ops, waitUntilFinished: wait)
            return
        }

        guard !wait else { return XCTFail("Submission must not wait for completion") }
        isSuspended = true
        let completion = waiter.completionBlock
        waiter.completionBlock = { [completed] in
            completion?()
            completed.fulfill()
        }
        entered.fulfill()
        guard release.wait(timeout: .now() + 8) == .success else {
            return XCTFail("Submission gate timed out")
        }
        guard !waiter.isFinished, !waiter.isCancelled else {
            return XCTFail("Foundation would reject the finished waiter")
        }
        super.addOperations(ops, waitUntilFinished: wait)
        submitted.fulfill()
    }
}

private final class TimeoutClient: NSObject, URLProtocolClient, @unchecked Sendable {
    let timeout = XCTestExpectation(description: "Only the deadline delivers a timeout")

    func urlProtocol(_: URLProtocol, didFailWithError error: Error) {
        XCTAssertEqual((error as? URLError)?.code, .timedOut)
        timeout.fulfill()
    }

    func urlProtocol(_: URLProtocol, didReceive _: URLResponse, cacheStoragePolicy _: URLCache.StoragePolicy) {
        XCTFail("Unexpected response")
    }

    func urlProtocol(_: URLProtocol, didLoad _: Data) { XCTFail() }
    func urlProtocolDidFinishLoading(_: URLProtocol) { XCTFail() }
    func urlProtocol(_: URLProtocol, wasRedirectedTo _: URLRequest, redirectResponse _: URLResponse) { XCTFail() }
    func urlProtocol(_: URLProtocol, cachedResponseIsValid _: CachedURLResponse) { XCTFail() }
    func urlProtocol(_: URLProtocol, didReceive _: URLAuthenticationChallenge) { XCTFail() }
    func urlProtocol(_: URLProtocol, didCancel _: URLAuthenticationChallenge) { XCTFail() }
}
