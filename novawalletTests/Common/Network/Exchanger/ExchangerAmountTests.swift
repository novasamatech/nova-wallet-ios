import XCTest
import BigInt
@testable import novawallet

final class ExchangerAmountTests: XCTestCase {
    func testRequestAmountsRoundDownToTheGrid() throws {
        XCTAssertEqual(try requestText(for: 12_345_678_901, precision: 10), "1.23456789")
        XCTAssertEqual(try requestText(for: 1_234_567_890_123_456_789, precision: 18), "1.23456789")
        XCTAssertEqual(try requestText(for: 1_500_000, precision: 6), "1.5")
        XCTAssertEqual(try requestText(for: 287_799, precision: 6), "0.287799")
        XCTAssertEqual(try requestText(for: BigUInt(10).power(21) - 1, precision: 6), "999999999999999.999999")
        XCTAssertEqual(ExchangerAmountFormatter.roundedDownToGrid(12_345_678_901, precision: 10), 12_345_678_900)
    }

    func testAmountsOffTheGridNeverBecomeRequests() {
        XCTAssertThrowsError(try requestText(for: 99, precision: 10)) { error in
            XCTAssertEqual(error as? ExchangerApiError, .amountOffGrid)
        }

        XCTAssertThrowsError(try requestText(for: BigUInt(10).power(21), precision: 6)) { error in
            XCTAssertEqual(error as? ExchangerApiError, .amountOffGrid)
        }
    }

    func testMinimumRoundsUpAndEstimatesRoundDownAtTheAssetPrecision() throws {
        let minPayAmount = try XCTUnwrap(ExchangerAmount(text: "0.2877999"))

        XCTAssertEqual(minPayAmount.balance(precision: 6, rounding: .ceiling), 287_800)
        XCTAssertEqual(minPayAmount.balance(precision: 6, rounding: .floor), 287_799)
        XCTAssertEqual(minPayAmount.balance(precision: 10, rounding: .ceiling), 2_877_999_000)
    }

    func testMinimumsRoundUpToTheGrid() {
        XCTAssertEqual(ExchangerAmountFormatter.roundedUpToGrid(12_345_678_901, precision: 10), 12_345_679_000)
        XCTAssertEqual(ExchangerAmountFormatter.roundedUpToGrid(12_345_678_900, precision: 10), 12_345_678_900)
    }

    private func requestText(for balance: Balance, precision: UInt16) throws -> String {
        try ExchangerAmountFormatter.requestAmount(for: balance, precision: precision).stringValue
    }
}
