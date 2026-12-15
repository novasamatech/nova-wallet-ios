import XCTest
import Cuckoo
import NovaAuth
import Operation_iOS
@testable import novawallet

final class EvmRpcProxyURLProtocolTests: XCTestCase {
    func testStopDuringSubmissionCancelsWithoutDelivery() throws {
        try assertCancellationDuringSubmission(stop: true)
    }

    func testDeadlineDuringSubmissionDeliversOneTimeout() throws {
        try assertCancellationDuringSubmission(stop: false)
    }

    private func assertCancellationDuringSubmission(stop: Bool) throws {
        let queue = SubmissionQueue()
        let authClient = MockNovaAuthClientProtocol()
        let path = "/v1/erpc/evm/1"
        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://infra.test"), generation: 0)
        let endpoint = NovaAuthEndpoint(context: context, client: authClient)
        EvmRpcProxyURLProtocol.install(endpoint: endpoint, operationQueue: queue)
        defer {
            queue.release.signal()
            queue.isSuspended = false
            EvmRpcProxyURLProtocol.install(endpoint: nil, operationQueue: queue)
        }

        let body = Data(#"{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}"#.utf8)
        let wrapper = CompoundOperationWrapper<NovaAuthResponse>.createWithError(NovaAuthError.cancelled)
        let target = wrapper.targetOperation
        stub(authClient) { stub in
            when(stub.createResponseWrapper(for: any(), beforeSend: any())).then { request, _ in
                XCTAssertEqual(request.method, .post)
                XCTAssertEqual(request.path, path)
                XCTAssertEqual(request.intent, .background)
                XCTAssertEqual(request.contentType, HttpContentType.json.rawValue)
                XCTAssertEqual(request.body, body)
                return wrapper
            }
        }

        let client = TimeoutClient()
        client.timeout.isInverted = stop
        client.timeout.assertForOverFulfill = true
        let budget: TimeInterval = 0.5
        var request = URLRequest(url: context.origin.url.appendingPathComponent(path), timeoutInterval: stop ? 15 : budget)
        request.httpMethod = "POST"
        request.httpBody = body
        let task = URLSession.shared.dataTask(with: request)
        XCTAssertTrue(EvmRpcProxyURLProtocol.canInit(with: task))
        task.cancel()
        var authorized = request
        authorized.setValue("Bearer existing", forHTTPHeaderField: "Authorization")
        XCTAssertFalse(EvmRpcProxyURLProtocol.canInit(with: authorized))

        let bridge = EvmRpcProxyURLProtocol(request: request, cachedResponse: nil, client: client)
        bridge.startLoading()
        wait(for: [queue.entered], timeout: 3)

        if stop {
            let stopping = expectation(description: "Stop races submission")
            DispatchQueue.global().async {
                stopping.fulfill()
                bridge.stopLoading()
            }
            wait(for: [stopping], timeout: 2)
        }

        let premature = XCTKVOExpectation(keyPath: "isFinished", object: target, expectedValue: true)
        premature.isInverted = true
        wait(for: [premature], timeout: stop ? 0.1 : budget * 2)
        queue.release.signal()
        wait(for: [queue.completed], timeout: 3)
        XCTAssertTrue(target.isCancelled)
        XCTAssertTrue(target.isFinished)
        wait(for: [client.timeout], timeout: stop ? 0.2 : 3)
        bridge.stopLoading()
    }
}

private final class SubmissionQueue: OperationQueue, @unchecked Sendable {
    let entered = XCTestExpectation(description: "Waiter ready for submission")
    let completed = XCTestExpectation(description: "Bridge processed waiter completion")
    let release = DispatchSemaphore(value: 0)

    override func addOperations(_ ops: [Operation], waitUntilFinished wait: Bool) {
        guard let waiter = ops.first as? BaseOperation<NovaAuthResponse> else {
            return super.addOperations(ops, waitUntilFinished: wait)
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
