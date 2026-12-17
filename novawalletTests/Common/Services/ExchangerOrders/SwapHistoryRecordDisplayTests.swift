import XCTest
@testable import novawallet

final class SwapHistoryRecordDisplayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMixedRefundOmitsUnknownAmountAndKeepsReportedPartialAmount() {
        func message(amount: String?) -> String {
            SwapOrderPresentation.refundMessage(
                amount: amount,
                token: "DOT",
                network: "Polkadot",
                originalPayment: "50 USDC",
                locale: Locale(identifier: "en")
            )
        }

        let unknown = message(amount: nil)
        XCTAssertTrue(unknown.contains("DOT"))
        XCTAssertTrue(unknown.contains("Polkadot"))
        XCTAssertFalse(unknown.contains("50"))

        let partial = message(amount: "9.8 DOT")
        XCTAssertTrue(partial.contains("9.8 DOT"))
        XCTAssertTrue(partial.contains("50 USDC"))
    }

    func testSigningPhaseNeverReadsFailed() {
        XCTAssertEqual(record(order: order(localPhase: .depositSigning)).displayStatus(at: now), .pending)
    }

    func testDepositEvidenceStaysAfterLaterAnswersDropIt() {
        var notFunded = order(localPhase: .depositFailed)

        notFunded.tracked = notFunded.tracked
            .merging(status(depositTxHash: "0xdeposit"), now: now)
            .merging(status(depositTxHash: nil), now: now.addingTimeInterval(30))

        XCTAssertTrue(notFunded.hasDepositEvidence)
        XCTAssertEqual(record(order: notFunded).displayStatus(at: now), .pending)
    }

    func testDepositProvenAbsentNeedsNotFundedPhaseAwaitingStateAndNoEvidence() {
        let cases: [(ExchangerOrderRecord, Bool)] = [
            (order(localPhase: .depositFailed), true),
            (order(localPhase: .depositFailed, reached: [.awaitingDeposit, .expired]), true),
            (order(localPhase: .handedOff), false),
            (order(state: .expired, localPhase: .depositFailed), false),
            (order(localPhase: .depositFailed, reached: [.confirming]), false),
            (order(localPhase: .depositFailed, providerDepositTxHash: "0xdeposit"), false),
            (order(localPhase: .depositFailed, payAmountActual: ExchangerAmount(units: 1, scale: 0)), false)
        ]

        for (index, (order, expected)) in cases.enumerated() {
            XCTAssertEqual(order.isDepositProvenAbsent, expected, "case \(index)")
        }
    }
}

private extension SwapHistoryRecordDisplayTests {
    func record(order: ExchangerOrderRecord) -> SwapHistoryRecord {
        SwapHistoryRecord(
            localId: UUID(),
            metaId: "wallet",
            createdAt: now.addingTimeInterval(-600),
            payChainAssetId: order.payAsset,
            receiveChainAssetId: order.receiveAsset,
            feeChainAssetId: order.payAsset,
            amountIn: 10_000_000_000,
            amountOutEstimate: 1_000_000_000_000_000,
            routeKind: .exchanger,
            legs: [],
            order: order
        )
    }

    func order(
        state: ExchangerOrderState = .awaitingDeposit,
        localPhase: ExchangerLocalPhase,
        reached: [ExchangerOrderState] = [],
        providerDepositTxHash: String? = nil,
        payAmountActual: ExchangerAmount? = nil
    ) -> ExchangerOrderRecord {
        ExchangerOrderRecord(
            orderId: "order0000000001",
            payAsset: ChainAssetId(chainId: "polkadot", assetId: 0),
            receiveAsset: ChainAssetId(chainId: "ethereum", assetId: 0),
            payAmount: ExchangerAmount(units: 1, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: localPhase,
            tracked: ExchangerOrderTrackedState(
                state: state,
                pollAfterSeconds: 30,
                nextCheckAt: now,
                payAmountActual: payAmountActual,
                providerDepositTxHash: providerDepositTxHash,
                stageReachedAt: Dictionary(uniqueKeysWithValues: reached.map { ($0.rawValue, now) })
            )
        )
    }

    func status(depositTxHash: String?) -> ExchangerOrderStatus {
        ExchangerOrderStatus(
            orderId: "order0000000001",
            state: .awaitingDeposit,
            pollAfterSeconds: 30,
            payAmount: ExchangerAmountPair(expected: nil, actual: nil),
            receiveAmount: ExchangerAmountPair(expected: nil, actual: nil),
            depositAddress: nil,
            payoutAddress: nil,
            refundAddress: nil,
            depositTxHash: depositTxHash,
            payoutTxHash: nil,
            refund: ExchangerRefund(amount: nil, txHash: nil),
            createdAt: nil,
            updatedAt: nil
        )
    }
}
