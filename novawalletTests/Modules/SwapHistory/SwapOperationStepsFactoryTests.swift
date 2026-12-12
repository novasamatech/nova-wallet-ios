import XCTest
@testable import novawallet

final class SwapOperationStepsFactoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let factory = SwapOperationStepsFactory()

    func testExchangingOrderShowsReachedStagesAndRunningPayout() {
        let steps = factory.createSteps(
            for: order(.exchanging, reached: [.confirming]),
            refundDetails: nil,
            locale: .current
        )

        XCTAssertEqual(steps.map(\.kind), ["done", "done", "inProgress"])
        XCTAssertNotNil(steps[0].time)
        XCTAssertNil(steps[1].time)
    }

    func testExpiredOrderFailsDepositAndLeavesLaterStagesNotRun() {
        let steps = factory.createSteps(for: order(.expired, reached: []), refundDetails: nil, locale: .current)

        XCTAssertEqual(steps.map(\.kind), ["failed", "notRun", "notRun"])
    }
}

private extension SwapOperationStepsFactoryTests {
    func order(_ state: ExchangerOrderState, reached: [ExchangerOrderState]) -> ExchangerOrderRecord {
        ExchangerOrderRecord(
            orderId: "order0000000001",
            payAsset: ChainAssetId(chainId: "polkadot", assetId: 0),
            receiveAsset: ChainAssetId(chainId: "ethereum", assetId: 0),
            payAmount: ExchangerAmount(units: 500, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: .handedOff,
            depositTxHash: nil,
            finalHandledAt: nil,
            tracked: ExchangerOrderTrackedState(
                state: state,
                pollAfterSeconds: 30,
                nextCheckAt: now,
                stageReachedAt: Dictionary(uniqueKeysWithValues: reached.map { ($0.rawValue, now) }),
                notFoundCount: 0
            )
        )
    }
}

private extension SwapExecutionStepViewModel {
    var kind: String {
        switch status {
        case .done: "done"
        case .inProgress: "inProgress"
        case .failed: "failed"
        case .attention: "attention"
        case .refunded: "refunded"
        case .notRun: "notRun"
        }
    }
}
