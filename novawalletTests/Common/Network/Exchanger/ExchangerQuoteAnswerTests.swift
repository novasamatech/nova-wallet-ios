import XCTest
@testable import novawallet

final class ExchangerQuoteAnswerTests: XCTestCase {
    private let usdt = ExchangerApiExamples.usdt
    private let eth = ExchangerApiExamples.eth

    func testSellAnswerForAnotherPayAmountBreaksTheContract() {
        let request = ExchangerQuoteRequest(payAsset: usdt, receiveAsset: eth, requested: .pay(99_000_000))

        XCTAssertThrowsError(try map(ExchangerApiExamples.quote, request: request)) { error in
            XCTAssertEqual(error as? ExchangerApiError, .contractMismatch)
        }
    }

    func testLongDecimalSellMatchesItsEchoOnTheGrid() throws {
        let request = ExchangerQuoteRequest(payAsset: eth, receiveAsset: usdt, requested: .pay(1_123_456_789_000_000_000))
        let answer = ExchangerApiExamples.quote.replacingOccurrences(
            of: #""payAmount":"100""#,
            with: #""payAmount":"1.12345678""#
        )

        guard case let .quote(quote) = try map(answer, request: request) else {
            return XCTFail("expected a quote when both pay amounts floor to the same grid step")
        }

        XCTAssertEqual(quote.payAmount, 1_123_456_780_000_000_000)
    }

    func testQuoteOutsideItsOwnLimitsIsOutOfRange() throws {
        let request = ExchangerQuoteRequest(payAsset: usdt, receiveAsset: eth, requested: .receive(400_000_000_000_000))
        let answer = ExchangerApiExamples.quote.replacingOccurrences(of: #""payAmount":"100""#, with: #""payAmount":"0.2""#)

        XCTAssertEqual(
            try map(answer, request: request),
            .outOfRange(reason: .belowMinimum, limits: ExchangerPayLimits(min: 287_800, max: nil))
        )
    }

    private func map(_ answer: String, request: ExchangerQuoteRequest) throws -> ExchangerQuoteAnswer {
        try ExchangerQuoteAnswer(
            answer: JSONDecoder().decode(ExchangerApi.QuoteAnswer.self, from: Data(answer.utf8)),
            request: request
        )
    }
}
