import XCTest
@testable import novawallet

final class ExchangerRateBandTests: XCTestCase {
    func testFreshAmountsStayInsideUntilTheRateDropsMoreThanOnePercent() {
        let reviewed = ExchangerRateBand.Amounts(pay: 1_000_000, receive: 2_000_000)
        let smallReviewed = ExchangerRateBand.Amounts(pay: 1, receive: 150)

        let rows: [(fresh: ExchangerRateBand.Amounts, reviewed: ExchangerRateBand.Amounts)] = [
            (ExchangerRateBand.Amounts(pay: 1_000_000, receive: 1_980_000), reviewed),
            (ExchangerRateBand.Amounts(pay: 1_000_000, receive: 1_979_999), reviewed),
            (ExchangerRateBand.Amounts(pay: 1_000_000, receive: 0), reviewed),
            (ExchangerRateBand.Amounts(pay: 500_000, receive: 1_100_000), reviewed),
            (ExchangerRateBand.Amounts(pay: 1, receive: 148), smallReviewed)
        ]

        let verdicts = rows.map { ExchangerRateBand.standard.contains($0.fresh, reviewed: $0.reviewed) }

        XCTAssertEqual(verdicts, [true, false, false, true, false])
    }
}
