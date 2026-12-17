import XCTest
@testable import novawallet

final class ExchangerOrderMergeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testFinalStateIsKeptWhileLaterAnswersFillIn() {
        let completed = pendingState().merging(status(.completed, pollAfter: nil), now: now)

        let merged = completed.merging(
            status(.exchanging, pollAfter: 15, payoutTxHash: "0xpayout"),
            now: now.addingTimeInterval(60)
        )

        XCTAssertEqual(merged.state, .completed)
        XCTAssertEqual(merged.payoutTxHash, "0xpayout")
        XCTAssertEqual(merged.stageReachedAt["completed"], now)
    }

    func testUnrecognizedStateStaysInProgressAndPollsAtAnswerValue() {
        let answered = pendingState().merging(status(.unrecognized("verifying"), pollAfter: 45), now: now)
        let silent = pendingState().merging(status(.unrecognized("verifying"), pollAfter: nil), now: now)

        XCTAssertEqual(answered.state, .unrecognized("verifying"))
        XCTAssertFalse(answered.state.isFinal)
        XCTAssertEqual(answered.nextCheckAt, now.addingTimeInterval(45))
        XCTAssertEqual(silent.nextCheckAt, now.addingTimeInterval(60))
    }
}

private extension ExchangerOrderMergeTests {
    func pendingState() -> ExchangerOrderTrackedState {
        ExchangerOrderTrackedState(state: .awaitingDeposit, pollAfterSeconds: 30, nextCheckAt: now)
    }

    func status(
        _ state: ExchangerOrderState,
        pollAfter: Int?,
        payoutTxHash: String? = nil
    ) -> ExchangerOrderStatus {
        ExchangerOrderStatus(
            orderId: "order0000000001",
            state: state,
            pollAfterSeconds: pollAfter,
            payAmount: ExchangerAmountPair(expected: nil, actual: nil),
            receiveAmount: ExchangerAmountPair(expected: nil, actual: nil),
            depositAddress: nil,
            payoutAddress: nil,
            refundAddress: nil,
            depositTxHash: nil,
            payoutTxHash: payoutTxHash,
            refund: ExchangerRefund(amount: nil, txHash: nil),
            createdAt: nil,
            updatedAt: nil
        )
    }
}
