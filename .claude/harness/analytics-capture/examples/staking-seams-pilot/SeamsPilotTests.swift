// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

final class AnalyticsSeamsHarnessTests: AnalyticsCaptureTestCase {}

extension AnalyticsSeamsHarnessTests {
    func testA1_DirectConfirmCompletes() {
        scenario({ makeStartStaking(direct: true) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverStartStakingInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.interactor?.calls.last, "submit")
            step("confirmation") { m.output.didReceiveConfirmation(model: HarnessFixture.submittedModel) }
        }
    }

    func testA2_PoolConfirmFails() {
        scenario({ makeStartStaking(direct: false) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverStartStakingInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.interactor?.calls.last, "submit")
            step("confirmation error") { m.output.didReceive(error: .confirmation(HarnessFixture.networkError)) }
        }
    }

    func testA3_DirectLeftWithoutConfirming() {
        scenario({ makeStartStaking(direct: true) }) { m in
            step("setup") { m.presenterEntry.setup() }
        }
    }

    func testA4_DirectFeeMissingThenFeeRetry() {
        scenario({ makeStartStaking(direct: true) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs without fee") { deliverStartStakingInputs(m, fee: false) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee error") { m.output.didReceive(error: .fee(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "estimateFee")
        }
    }
}
