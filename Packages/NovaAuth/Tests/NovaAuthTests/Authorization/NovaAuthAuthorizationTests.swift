@testable import NovaAuth
import XCTest

final class NovaAuthAuthorizationTests: XCTestCase {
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
        harness.server.business = { _ in .init(status: 429, headers: ["Retry-After": "20"]) }
        try execute(auth.createResponseWrapper(for: harness.request(context), beforeSend: {}))
        let background = try harness.request(context, background: true)
        assertError(.cooldown(retryAfter: 20), auth.createResponseWrapper(for: background, beforeSend: {}))
        XCTAssertEqual(harness.server.businessRequests.count, 1)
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
