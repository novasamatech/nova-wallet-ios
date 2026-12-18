import BigInt
@testable import novawallet
import XCTest

final class EvmFeeModelTests: XCTestCase {
    private let baseFee: BigUInt = 106_500_000
    private let gasLimit: BigUInt = 21000

    func testNovaFeeShowsExpectedPriceAndReservesMaxFee() {
        let cases: [(nodeTip: BigUInt, signedTip: BigUInt, unitPrice: BigUInt, cap: BigUInt)] = [
            (6232, 1_000_000, 107_500_000, 214_000_000),
            (2_000_000_000, 2_000_000_000, 2_106_500_000, 2_213_000_000)
        ]

        for row in cases {
            let label = "Node tip \(row.nodeTip)"
            let price = EvmEip1559Fee.nova(baseFee: baseFee, nodeTip: row.nodeTip)
            let model = EvmFeeModel(gasLimit: gasLimit, eip1559: price)

            XCTAssertEqual(model.gasPrice, row.unitPrice, label)
            XCTAssertEqual(model.fee, row.unitPrice * gasLimit, label)
            XCTAssertEqual(model.reserve, row.cap * gasLimit, label)

            guard case let .eip1559(fees) = model.transactionPrice.pricing else {
                XCTFail("Expected EIP-1559 pricing for node tip \(row.nodeTip)")
                continue
            }

            XCTAssertEqual(model.transactionPrice.gasLimit, gasLimit, label)
            XCTAssertEqual(fees.maxPriorityFeePerGas, row.signedTip, label)
            XCTAssertEqual(fees.maxFeePerGas, row.cap, label)
        }
    }

    func testForcingLegacyPricesAtExpectedGasPrice() {
        let price = EvmEip1559Fee.nova(baseFee: baseFee, nodeTip: 6232)
        let model = EvmFeeModel(gasLimit: gasLimit, eip1559: price).forcingLegacy()

        guard case let .legacy(gasPrice) = model.transactionPrice.pricing else {
            return XCTFail("Expected legacy pricing")
        }

        XCTAssertEqual(gasPrice, price.expectedGasPrice)
        XCTAssertEqual(model.reserve, price.expectedGasPrice * gasLimit)
    }
}
