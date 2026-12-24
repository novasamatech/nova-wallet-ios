// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func testR1_InitiatedOnceWhenReady() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("positions synced") { m.output.didReceivePositionsSyncFailed(false) }
        }
    }

    func testR2_WatchOnlyBlocked() {
        scenario({ makeClaimRewards(accountType: .watchOnly) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
        }
    }

    func testR3_PendingClaimBlocked() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("inputs") { deliverClaimInputs(m) }
            step("pending claim") { m.output.didReceive(pendingClaimHotkeys: [HarnessFixture.validatorA]) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testR4_FreshClaimableBelowMinimumBlocked() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions below minimum") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao / 20))
            }
            step("inputs") { deliverClaimInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testR5_StaleThenFeeMissingThenLowBalance() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions sync failed") { m.output.didReceivePositionsSyncFailed(true) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("positions synced") {
                m.output.didReceivePositionsSyncFailed(false)
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("inputs with low balance") { deliverClaimInputs(m, balance: 1000) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testR6_PreflightFailureRetriedThenVerifyAtTapRetry() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price fee balance deposit") {
                m.output.didReceivePrice(HarnessFixture.price)
                m.output.didReceiveFee(HarnessFixture.fee)
                m.output.didReceiveAssetBalance(HarnessFixture.balance(10 * HarnessFixture.tao))
                m.output.didReceiveExistentialDeposit(HarnessFixture.existentialDeposit)
            }
            step("preflight failure") { m.output.didReceiveBaseError(.preflightFailed(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "refreshPreflight")
            step("preflight") { m.output.didReceivePreflight(HarnessFixture.preflight()) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testR7_SyncFailedThenPriceInitiated() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions sync failed") { m.output.didReceivePositionsSyncFailed(true) }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
        }
    }

    func testR8_FeePaidButExistentialDepositViolated() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("inputs with balance short of fee plus deposit") {
                deliverClaimInputs(m, balance: HarnessFixture.feeAmount + 100)
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testR9_VerifyAtTapRetryIntoLowBalance() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("inputs") { deliverClaimInputs(m) }
            step("confirm without positions") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("balance drops") { m.output.didReceiveAssetBalance(HarnessFixture.balance(1000)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testR9_VerifyAtTapRetryIntoPendingClaim() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("inputs") { deliverClaimInputs(m) }
            step("confirm without positions") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.claimPositions(redeemable: HarnessFixture.tao))
            }
            step("pending claim") { m.output.didReceive(pendingClaimHotkeys: [HarnessFixture.validatorA]) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testR9_VerifyAtTapRetryIntoStalePositions() {
        scenario({ makeClaimRewards() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
            step("inputs") { deliverClaimInputs(m) }
            step("confirm without positions") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("positions sync failed") { m.output.didReceivePositionsSyncFailed(true) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }
}
