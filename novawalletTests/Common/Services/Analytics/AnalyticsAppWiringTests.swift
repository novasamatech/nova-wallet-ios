import XCTest
import SubstrateSdk
@testable import novawallet

final class AnalyticsAppWiringTests: XCTestCase {
    func testSwapLoadFailureReasons() {
        let timeout = JSONRPCOperationError.timeout
        let wrappedTimeout = NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: timeout])
        XCTAssertEqual(timeout.analyticsSwapLoadFailureReason, .networkError)
        XCTAssertEqual(wrappedTimeout.analyticsSwapLoadFailureReason, .networkError)

        let wrapped = NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.timedOut)])
        XCTAssertEqual(wrapped.analyticsSwapLoadFailureReason, .networkError)
        XCTAssertEqual(ExchangerQuoteError.unavailable(.transportUnavailable).analyticsSwapLoadFailureReason, .networkError)
        XCTAssertEqual(ExchangerQuoteError.unavailable(.serviceUnavailable).analyticsSwapLoadFailureReason, .unknown)
        XCTAssertEqual(URLError(.badURL).analyticsSwapLoadFailureReason, .unknown)
        XCTAssertEqual(URLError(.cancelled).analyticsSwapLoadFailureReason, .unknown)
    }

    func testAnalyticsQueueIsSerial() {
        XCTAssertEqual(OperationManagerFacade.analyticsQueue.maxConcurrentOperationCount, 1)
    }

    func testGlobalConfigDecodesTheInfraUrl() throws {
        let json = Data(#"{"multiStakingApiUrl":"https://a.example","multisigsApiUrl":"https://b.example","proxyApiUrl":"https://c.example","infraUrl":"https://infra.example/"}"#.utf8)

        let config = try JSONDecoder().decode(GlobalConfig.self, from: json)

        XCTAssertEqual(config.infraUrl.absoluteString, "https://infra.example/")
    }
}
