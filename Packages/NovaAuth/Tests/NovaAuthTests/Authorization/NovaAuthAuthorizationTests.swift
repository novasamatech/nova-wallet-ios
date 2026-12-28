@testable import NovaAuth
import XCTest

final class NovaAuthAuthorizationTests: XCTestCase {
    func testPostReplaysOnlyOnceAndOnlyForMatchingInvalidTokenEnvelope() throws {
        let denial = FakeAuthServer.Reply(
            status: 401,
            headers: ["WWW-Authenticate": #"Bearer error="invalid_token""#],
            body: FakeAuthServer.error("invalid_token")
        )
        for body in [Data(), FakeAuthServer.error("insufficient_scope")] {
            var mismatch = denial
            mismatch.body = body
            let rejected = try executePost(replies: [mismatch])
            XCTAssertEqual(rejected.response.statusCode, 401)
            XCTAssertEqual(rejected.body, body)
        }

        let renewed = try executePost(replies: [denial, .init(status: 204)])
        XCTAssertEqual(renewed.response.statusCode, 204)
        XCTAssertThrowsError(try executePost(replies: [denial, denial])) {
            XCTAssertEqual($0 as? NovaAuthError, .authorizationDenied(requestID: nil))
        }
    }

    private func executePost(replies: [FakeAuthServer.Reply]) throws -> NovaAuthResponse {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        let request = try NovaAuthRequest(
            context: context, method: .post, path: "/v1/exchanger-a/orders",
            queryItems: [URLQueryItem(name: "ref", value: "a&b")],
            body: Data(#"{"amount":"42"}"#.utf8), contentType: "application/json"
        )
        let url = try request.makeURL()
        var pending = replies.makeIterator()
        harness.server.business = { _ in pending.next() ?? .init(status: 500) }
        var beforeSendCount = 0

        defer {
            let sent = harness.server.businessRequests
            XCTAssertEqual(sent.count, replies.count)
            XCTAssertEqual(beforeSendCount, replies.count)
            XCTAssertEqual(harness.server.count("/tokens"), replies.count)
            for (index, attempt) in sent.enumerated() {
                XCTAssertEqual(attempt.httpMethod, "POST")
                XCTAssertEqual(attempt.url, url)
                XCTAssertEqual(attempt.httpBody, request.body)
                XCTAssertEqual(attempt.value(forHTTPHeaderField: "Authorization"), "Bearer bearer-\(index + 1)")
            }
        }

        return try execute(auth.createResponseWrapper(for: request, beforeSend: { beforeSendCount += 1 }))
    }

    func testHeadInvalidTokenReplaysOnceWithAFreshBearerThenEndsDenied() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        harness.server.business = { _ in
            .init(status: 401, headers: ["WWW-Authenticate": "Bearer error=\"invalid_token\""])
        }
        let request = try NovaAuthRequest(
            context: context, method: .head, path: "/v1/example", queryItems: [],
            body: nil, contentType: nil
        )
        assertError(.authorizationDenied(requestID: nil), auth.createResponseWrapper(for: request, beforeSend: {}))
        XCTAssertEqual(
            harness.server.businessRequests.map { $0.value(forHTTPHeaderField: "Authorization") },
            ["Bearer bearer-1", "Bearer bearer-2"]
        )
    }

    func testExtraHeaderReachesServerOnFirstSendAndOnInvalidTokenReplay() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        harness.server.business = { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer-1"
                ? .init(status: 401, headers: ["WWW-Authenticate": "Bearer error=\"invalid_token\""])
                : .init(status: 204)
        }
        let request = try NovaAuthRequest(
            context: context, method: .head, path: "/v1/example", queryItems: [],
            body: nil, contentType: nil, headers: ["X-Trace": "on"]
        )
        try execute(auth.createResponseWrapper(for: request, beforeSend: {}))
        XCTAssertEqual(
            harness.server.businessRequests.map { $0.value(forHTTPHeaderField: "X-Trace") },
            ["on", "on"]
        )
    }

    func testReservedOrMalformedExtraHeadersAreRefusedAtInit() throws {
        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://auth.example.com"), generation: 0)
        let refused: [[String: String]] = [
            ["Authorization": "Bearer other"],
            ["content-length": "0"],
            ["Host": "other.example.com"],
            ["cookie": "a=b"],
            ["X-Client-Id": "11111111-1111-4111-8111-000000000001"],
            ["": "on"],
            ["X-Trace": "on\r\nX-Injected: on"],
            ["X-Trace": "on", "x-trace": "off"]
        ]
        for headers in refused {
            XCTAssertThrowsError(try NovaAuthRequest(
                context: context, method: .get, path: "/v1/example", queryItems: [],
                body: nil, contentType: nil, headers: headers
            )) {
                XCTAssertEqual($0 as? NovaAuthError, .invalidRequest, "\(headers)")
            }
        }
    }

    func testBusinessDatasetOutageDoesNotThrottleLaterDemand() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        harness.server.business = { request in
            request.url?.path == "/v1/example/upload"
                ? .init(status: 204)
                : .init(status: 503, headers: ["Retry-After": "20"], body: FakeAuthServer.error("dataset_unavailable"))
        }
        try execute(auth.createResponseWrapper(for: harness.request(context), beforeSend: {}))
        try execute(auth.createResponseWrapper(for: harness.request(context, background: true), beforeSend: {}))
        let retry = try harness.request(context)
        try execute(auth.createResponseWrapper(for: retry, beforeSend: {}))
        XCTAssertEqual(harness.server.businessRequests.count, 3)
    }

    func testOriginThrottleBlocksAllServices() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        harness.server.business = { _ in
            .init(status: 429, headers: ["Retry-After": "20"], body: FakeAuthServer.error("rate_limited"))
        }
        try execute(auth.createResponseWrapper(for: harness.request(context), beforeSend: {}))
        let background = try harness.request(context, background: true)
        assertError(.cooldown(retryAfter: 20), auth.createResponseWrapper(for: background, beforeSend: {}))
        XCTAssertEqual(harness.server.businessRequests.count, 1)
    }

    func testRateLimitWithoutAttestationEnvelopePassesThrough() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        let body = Data(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32005,"message":"Capacity exceeded"}}"#.utf8)
        harness.server.business = { request in
            request.httpMethod == "POST"
                ? .init(status: 429, headers: ["Retry-After": "20"], body: body)
                : .init(status: 204)
        }
        let post = try harness.request(context, background: true)
        let response = try execute(auth.createResponseWrapper(for: post, beforeSend: {}))
        XCTAssertEqual(response.response.statusCode, 429)
        XCTAssertEqual(response.response.value(forHTTPHeaderField: "Retry-After"), "20")
        XCTAssertEqual(response.body, body)
        let followup = try execute(auth.createResponseWrapper(for: harness.request(context), beforeSend: {}))
        XCTAssertEqual(followup.response.statusCode, 204)
        XCTAssertEqual(harness.server.businessRequests.count, 2)
    }

    func testCompletedExchangeReleasesItsOperationsAndCallerClosure() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        let released = expectation(description: "caller closure released")
        try autoreleasepool {
            let witness = ReleaseWitness { released.fulfill() }
            let wrapper = try auth.createResponseWrapper(for: harness.request(context), beforeSend: {
                withExtendedLifetime(witness) {}
            })
            try execute(wrapper)
        }
        wait(for: [released], timeout: 5)
    }
}

private final class ReleaseWitness {
    let onRelease: () -> Void
    init(onRelease: @escaping () -> Void) {
        self.onRelease = onRelease
    }

    deinit { onRelease() }
}
