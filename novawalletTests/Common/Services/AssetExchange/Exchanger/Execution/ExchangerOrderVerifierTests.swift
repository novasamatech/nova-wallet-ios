import XCTest
@testable import novawallet

final class ExchangerOrderVerifierTests: XCTestCase {
    private let payChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, assetPresicion: 10)
    private let receiveChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2)
    private let payoutId = Data.random(of: 32)!
    private let refundId = Data.random(of: 32)!

    func testNumericallyEqualAmountAndSameAccountsPass() throws {
        let order = try createOrder()

        XCTAssertNoThrow(try verify(order))
    }

    func testPayoutOfAnotherAccountFails() throws {
        let order = try createOrder(payout: refundId.toAddress(using: receiveChain.chainFormat))

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .payoutMismatch)
        }
    }

    func testRefundToAnotherAccountFails() throws {
        let order = try createOrder(refund: payoutId.toAddress(using: payChain.chainFormat))

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .refundMismatch)
        }
    }

    func testInvalidDepositAddressFails() throws {
        let order = try createOrder(deposit: "invalid")

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .invalidDepositAddress)
        }
    }

    func testChangedPayAmountFails() throws {
        let order = try createOrder(payAmount: "10.01")

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .payAmountMismatch)
        }
    }

    func testOrderNotAwaitingTheDepositFails() throws {
        let order = try createOrder(state: .confirming)

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .notAwaitingDeposit)
        }
    }

    func testOrderIdOutsideThePatternFails() throws {
        let order = try createOrder(orderId: "A1B2C3D4E5F6A7B8")

        XCTAssertThrowsError(try verify(order)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .invalidOrderId)
        }
    }

    func testReceiveAmountJustBelowTheReviewedRateFails() throws {
        let order = try createOrder(receiveEstimate: 98)

        XCTAssertThrowsError(try verify(order, reviewedReceive: 100)) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .amountsOutOfBand)
        }
    }

    private func verify(_ order: ExchangerCreatedOrder, reviewedReceive: Balance = 1) throws {
        let request = try createRequest()
        let reviewed = ExchangerRateBand.Amounts(pay: request.payAmount, receive: reviewedReceive)
        try ExchangerOrderVerifier.verify(order, against: request, reviewed: reviewed, band: .standard)
    }

    private func createRequest() throws -> ExchangerOrderRequest {
        ExchangerOrderRequest(
            payAsset: payChain.utilityChainAsset()!,
            receiveAsset: receiveChain.utilityChainAsset()!,
            payAmount: 100_000_000_000,
            payoutAddress: try payoutId.toAddress(using: receiveChain.chainFormat),
            refundAddress: try refundId.toAddress(using: payChain.chainFormat)
        )
    }

    private func createOrder(
        payout: AccountAddress? = nil,
        refund: AccountAddress? = nil,
        deposit: AccountAddress? = nil,
        payAmount: String = "10.00",
        state: ExchangerOrderState = .awaitingDeposit,
        orderId: String = "a1b2c3d4e5f6a7b8",
        receiveEstimate: Balance = 1
    ) throws -> ExchangerCreatedOrder {
        ExchangerCreatedOrder(
            orderId: orderId,
            orderKey: try XCTUnwrap(ExchangerApiExamples.orderCredential),
            state: state,
            pollAfterSeconds: 30,
            depositAddress: try deposit ?? AccountId(repeating: 3, count: 32).toAddress(using: payChain.chainFormat),
            payAmount: ExchangerAmount(text: payAmount)!,
            sentPayAmount: ExchangerAmount(text: "10")!,
            receiveEstimate: receiveEstimate,
            payoutAddress: try payout ?? payoutId.toAddress(using: receiveChain.chainFormat),
            refundAddress: try refund ?? refundId.toAddress(using: payChain.chainFormat)
        )
    }
}
