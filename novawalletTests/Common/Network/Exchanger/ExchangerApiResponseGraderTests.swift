import XCTest
import NovaAuth
@testable import novawallet

final class ExchangerApiResponseGraderTests: XCTestCase {
    func testQuoteAnswers() {
        XCTAssertEqual(grade(451, "region_unavailable", route: .quote), .regionRefused)
        XCTAssertEqual(grade(409, "pair_unavailable", route: .quote), .pairUnavailable)
        XCTAssertEqual(grade(400, "invalid_request", route: .quote), .invalidRequest)
        XCTAssertEqual(grade(404, "route_not_found", route: .quote), .contractMismatch)
        XCTAssertEqual(grade(503, "rate_limited", route: .quote), .rateLimited(retryAfter: nil))
        XCTAssertEqual(grade(429, nil, retryAfter: 5, route: .quote), .rateLimited(retryAfter: 5))
        XCTAssertEqual(grade(502, "upstream_unavailable", route: .quote), .serviceUnavailable)
        XCTAssertEqual(grade(500, "internal_error", route: .quote), .serviceUnavailable)
    }

    func testOrderAnswers() {
        XCTAssertEqual(grade(451, "region_unavailable", route: .order), .regionRefused)
        XCTAssertEqual(grade(409, "pair_unavailable", route: .order), .pairUnavailable)
        XCTAssertEqual(grade(409, "amount_out_of_range", route: .order), .amountOutOfRange)
        XCTAssertEqual(grade(400, "invalid_request", route: .order), .invalidRequest)
        XCTAssertEqual(grade(400, "invalid_address", route: .order), .invalidAddress)
        XCTAssertEqual(grade(503, "client_address_unavailable", route: .order), .notCreated)
        XCTAssertEqual(grade(404, "route_not_found", route: .order), .contractMismatch)
        XCTAssertEqual(grade(502, "upstream_unavailable", route: .order), .orderMayExist)
        XCTAssertEqual(grade(500, "internal_error", route: .order), .orderMayExist)
        XCTAssertEqual(grade(503, "rate_limited", route: .order), .orderMayExist)
        XCTAssertEqual(grade(429, nil, retryAfter: 5, route: .order), .orderMayExist)
    }

    func testRegionAndStatusAnswers() {
        XCTAssertEqual(grade(451, "region_unavailable", route: .regionCheck), .regionRefused)
        XCTAssertEqual(grade(451, nil, route: .regionCheck), .regionRefused)
        XCTAssertEqual(grade(451, "region_unavailable", route: .orderStatus), .serviceUnavailable)
        XCTAssertEqual(grade(404, "order_not_found", route: .orderStatus), .orderNotFound)
        XCTAssertEqual(grade(404, "route_not_found", route: .orderStatus), .serviceUnavailable)
        XCTAssertEqual(grade(400, "invalid_request", route: .orderStatus), .invalidRequest)
        XCTAssertEqual(grade(503, "assets_unavailable", route: .assets), .serviceUnavailable)
    }

    func testFailuresWithoutAnAnswer() {
        XCTAssertEqual(map(URLError(.timedOut), route: .quote, wasSent: true), .serviceUnavailable)
        XCTAssertEqual(map(NovaAuthError.transport(.timedOut), route: .order, wasSent: true), .orderMayExist)
        XCTAssertEqual(map(NovaAuthError.unsupported, route: .order, wasSent: false), .notCreated)
        XCTAssertEqual(map(NovaAuthError.authorizationDenied(requestID: nil), route: .order, wasSent: true), .notCreated)
        XCTAssertEqual(
            map(ExchangerApiError.rateLimited(retryAfter: 1), route: .order, wasSent: false),
            .rateLimited(retryAfter: 1)
        )
    }

    private func grade(_ status: Int, _ code: String?, retryAfter: TimeInterval? = nil, route: ExchangerApiRoute) -> ExchangerApiError {
        ExchangerApiResponseGrader.grade(status: status, code: code, retryAfter: retryAfter, route: route)
    }

    private func map(_ error: Error, route: ExchangerApiRoute, wasSent: Bool) -> ExchangerApiError {
        ExchangerApiResponseGrader.map(error, route: route, wasSent: wasSent)
    }
}
