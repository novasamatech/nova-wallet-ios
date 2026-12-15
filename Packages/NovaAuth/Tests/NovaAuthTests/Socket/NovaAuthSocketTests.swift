@testable import NovaAuth
import XCTest

final class NovaAuthSocketTests: XCTestCase {
    func testInvalidTokenUpgradeReadmitsOnceThenDenies() throws {
        let harness = try AuthHarness()
        let (auth, context) = try registered(harness)
        let request = try harness.request(context)
        harness.server.business = { _ in
            .init(status: 401, headers: ["WWW-Authenticate": #"Bearer error="invalid_token""#])
        }

        assertError(.authorizationDenied(requestID: nil), auth.createSocketWrapper(for: request))
        XCTAssertEqual(
            harness.server.businessRequests.map { $0.value(forHTTPHeaderField: "Authorization") },
            ["Bearer bearer-1", "Bearer bearer-2"]
        )
    }
}
