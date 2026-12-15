@testable import NovaAuth
import XCTest

final class NovaAuthSocketTests: XCTestCase {
    func testInvalidTokenUpgradeReadmitsOnceThenDenies() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        let path = "/v1/erpc/evm/1"
        let request = try NovaAuthRequest(
            context: context, method: .get, path: path, queryItems: [],
            body: nil, contentType: nil, intent: .background
        )
        let httpsURL = try request.makeURL()
        let wssURL = try XCTUnwrap(URL(string: "wss://auth.example.com" + path))
        let header = "Bearer error=\"invalid_token\""
        harness.socket.refusals = try (1 ... 2).map { _ in
            let response = try XCTUnwrap(HTTPURLResponse(
                url: wssURL, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: ["WWW-Authenticate": header]
            ))
            let refusal = try XCTUnwrap(NovaAuthSocketTransport.refusedResponse(response, httpsURL: httpsURL))
            XCTAssertEqual(refusal.response.url?.absoluteString, "https://auth.example.com" + path)
            XCTAssertEqual(refusal.response.statusCode, 401)
            XCTAssertEqual(refusal.response.value(forHTTPHeaderField: "WWW-Authenticate"), header)
            XCTAssertTrue(refusal.body.isEmpty)
            return refusal
        }

        assertError(.authorizationDenied(requestID: nil), auth.createSocketWrapper(for: request))
        XCTAssertEqual(harness.socket.requests.map(\.url), [httpsURL, httpsURL])
        XCTAssertEqual(harness.socket.requests.map(\.httpMethod), ["GET", "GET"])
        XCTAssertEqual(
            harness.socket.requests.map { $0.value(forHTTPHeaderField: "Authorization") },
            ["Bearer bearer-1", "Bearer bearer-2"]
        )
    }
}
