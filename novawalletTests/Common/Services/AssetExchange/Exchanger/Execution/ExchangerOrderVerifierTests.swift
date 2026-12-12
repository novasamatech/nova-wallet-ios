import XCTest
@testable import novawallet

final class ExchangerOrderVerifierTests: XCTestCase {
    private let payChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
    private let receiveChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2)
    private let payoutId = Data.random(of: 32)!
    private let refundId = Data.random(of: 32)!

    func testNumericallyEqualAmountAndSameAccountsPass() throws {
        let order = try createOrder(payout: try payoutId.toAddress(using: receiveChain.chainFormat))

        XCTAssertNoThrow(try verify(order))
    }

    func testPayoutOfAnotherAccountFails() throws {
        let order = try createOrder(payout: try Data.random(of: 32)!.toAddress(using: receiveChain.chainFormat))

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .payoutMismatch)
        }
    }

    func testChangedPayAmountFails() throws {
        let order = try createOrder(payout: try payoutId.toAddress(using: receiveChain.chainFormat), payAmount: "10.01")

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .payAmountMismatch)
        }
    }

    func testOrderNotAwaitingTheDepositFails() throws {
        let order = try createOrder(payout: try payoutId.toAddress(using: receiveChain.chainFormat), state: .confirming)

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .notAwaitingDeposit)
        }
    }

    func testOrderIdOutsideThePatternFails() throws {
        let order = try createOrder(payout: try payoutId.toAddress(using: receiveChain.chainFormat), orderId: "A1B2C3D4E5F6A7B8")

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .invalidOrderId)
        }
    }

    func testReceiveAmountJustBelowTheReviewedRateFails() throws {
        let order = try createOrder(payout: try payoutId.toAddress(using: receiveChain.chainFormat), receiveEstimate: 98)

        XCTAssertThrowsError(try verify(order, reviewed: ExchangerRateBand.Amounts(pay: 1, receive: 100))) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .amountsOutOfBand)
        }
    }

    private func verify(
        _ order: ExchangerCreatedOrder,
        reviewed: ExchangerRateBand.Amounts = ExchangerRateBand.Amounts(pay: 1, receive: 1)
    ) throws {
        try ExchangerOrderVerifier.verify(order, against: createRequest(), reviewed: reviewed, band: .standard)
    }

    private func createRequest() throws -> ExchangerOrderRequest {
        ExchangerOrderRequest(
            payAsset: payChain.utilityChainAsset()!,
            receiveAsset: receiveChain.utilityChainAsset()!,
            payAmount: 1,
            payoutAddress: try payoutId.toAddress(using: receiveChain.chainFormat),
            refundAddress: try refundId.toAddress(using: payChain.chainFormat)
        )
    }

    private func createOrder(
        payout: AccountAddress,
        payAmount: String = "10.00",
        state: ExchangerOrderState = .awaitingDeposit,
        orderId: String = "a1b2c3d4e5f6a7b8",
        receiveEstimate: Balance = 1
    ) throws -> ExchangerCreatedOrder {
        ExchangerCreatedOrder(
            orderId: orderId,
            state: state,
            pollAfterSeconds: 30,
            depositAddress: try Data.random(of: 32)!.toAddress(using: payChain.chainFormat),
            payAmount: ExchangerAmount(text: payAmount)!,
            sentPayAmount: ExchangerAmount(text: "10")!,
            receiveEstimate: receiveEstimate,
            payoutAddress: payout,
            refundAddress: try refundId.toAddress(using: payChain.chainFormat)
        )
    }
}
