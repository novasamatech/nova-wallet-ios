// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func testU1_RootHoldActiveBlocked() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions()) }
            step("root holds") {
                m.output.didReceiveRootHolds([
                    HarnessFixture.validatorA: SubtensorRootHold(interval: 1000, lastStakeBlock: 500)
                ])
            }
            step("block number") { m.output.didReceiveBlockNumber(600) }
        }
    }

    func testU2_RootAllLockedBlocked() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions all locked") {
                m.output.didReceivePositions(
                    HarnessFixture.rootPositions(availability: SubtensorPallet.StakeAvailability(available: 0))
                )
            }
        }
    }

    func testU3_RootPartialInitiated() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions()) }
            step("inputs") { deliverUnstakeInputs(m) }
            step("amount") { m.presenterEntry.updateAmount(4) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testU3_RootPartialWithLockedStakeInitiated() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions partly locked") {
                m.output.didReceivePositions(
                    HarnessFixture.rootPositions(
                        availability: SubtensorPallet.StakeAvailability(available: 8 * HarnessFixture.tao)
                    )
                )
            }
            step("inputs") { deliverUnstakeInputs(m) }
            step("amount") { m.presenterEntry.updateAmount(4) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testU4_SubnetSellWithSlippageInitiated() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: 10)
            step("proceed") { m.presenterEntry.proceed() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.sellQuote(alpha: 10 * HarnessFixture.tao)))
            }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testU5_SubnetsInfoFailureRetried() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("subnets info failure") { m.output.didReceiveSubnetsInfoError(HarnessFixture.networkError) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "loadSubnetsInfo")
        }
    }

    func testU6_SubnetMissingTwiceRetryAlertRetried() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("subnets info without the subnet") { m.output.didReceiveSubnetsInfo(HarnessFixture.emptySubnetsInfo) }
            step("subnets info without the subnet") { m.output.didReceiveSubnetsInfo(HarnessFixture.emptySubnetsInfo) }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "loadSubnetsInfo")
        }
    }

    func testU7_DustDroppedThenExceedsAvailableThenStalePositions() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: Decimal(string: "99.99")!)
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("amount above available with quote and shield") {
                m.presenterEntry.updateAmount(150)
                m.output.didReceiveQuote(HarnessFixture.sellQuote(alpha: 150 * HarnessFixture.tao))
                deliverShield(m.output, m.interactor, available: false)
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("positions sync failed") { m.output.didReceivePositionsSyncFailed(true) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU8_RootFeeFailureRetried() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions()) }
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.contains("estimateFee"), true)
        }
    }

    func testU9_SubnetTradesUnavailableThenProceedBlocked() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: 10)
            step("quote failed nova fee unavailable") {
                m.output.didReceiveBaseError(.quoteFailed(SubtensorOperationError.novaFeeUnavailable))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testU10_RootHoldsFailureRetried() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions()) }
            step("root holds failure") { m.output.didReceiveBaseError(.rootHoldsFailed(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "retryRootHolds")
        }
    }

    func testU11_SellFeeMissingThenFeePayerShort() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: 10, fee: false)
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee and balance short of fee plus deposit") {
                m.output.didReceiveFee(HarnessFixture.fee)
                m.output.didReceiveAssetBalance(HarnessFixture.balance(HarnessFixture.feeAmount + 100))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU12_SellPriceImpactProceededThenRateUpdatedConfirmed() {
        let tolerance = HarnessFixture.wideTolerance
        let alpha = 10 * HarnessFixture.tao

        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid, slippage: tolerance) }) { m in
            prepareUnstakeSubnet(
                m,
                amount: 10,
                quote: HarnessFixture.sellQuote(alpha: alpha, impactPercent: 1, tolerance: tolerance)
            )
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap proceed") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.pendingValidatingQuotes, 1)
            step("validating quote moved") {
                resolveValidatingQuote(
                    m.interactor,
                    .success(
                        HarnessFixture.sellQuote(alpha: alpha, spot: HarnessFixture.sellFallenSpot, tolerance: tolerance)
                    )
                )
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap confirm") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testU13_SellValidatingQuoteFailsWithLiquidity() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: 10)
            step("proceed") { m.presenterEntry.proceed() }
            step("validating quote failed") {
                resolveValidatingQuote(m.interactor, .failure(HarnessFixture.networkError))
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU14_SellQuoteMissingThenOrderTooLarge() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: 10)
            step("amount changed and shield") {
                m.presenterEntry.updateAmount(12)
                deliverShield(m.output, m.interactor, available: false)
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("quote outside its own limit") {
                m.output.didReceiveQuote(HarnessFixture.sellQuote(alpha: 12 * HarnessFixture.tao, impactPercent: 1))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU15_RootFeeFromPositionShort() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions(alpha: 500_000)) }
            step("inputs with empty balance") { deliverUnstakeInputs(m, balance: 0) }
            step("amount") { m.presenterEntry.updateAmount(Decimal(string: "0.0004")) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU16_RootUnlockIntervalBlocked() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.rootPositions()) }
            step("inputs with unlock interval") {
                deliverUnstakeInputs(m, preflight: HarnessFixture.preflight(unlockInterval: 1000, lastStakeBlock: 500))
            }
            step("block number") { m.output.didReceiveBlockNumber(600) }
            step("amount") { m.presenterEntry.updateAmount(4) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU17_RootGroupExitHoldBlocked() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("two positions") { m.output.didReceivePositions(HarnessFixture.rootGroupPositions()) }
            step("inputs with unlock interval without fee") {
                deliverUnstakeInputs(
                    m,
                    hotkeys: [HarnessFixture.validatorA, HarnessFixture.validatorB],
                    preflight: HarnessFixture.preflight(unlockInterval: 1000),
                    fee: false
                )
            }
            step("block number") { m.output.didReceiveBlockNumber(600) }
            step("amount") { m.presenterEntry.updateAmount(15) }
            step("fee") { m.output.didReceiveFee(HarnessFixture.fee) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU18_SellRemainderErasedBlocked() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(
                m,
                amount: Decimal(string: "99.99")!,
                positions: HarnessFixture.subnetPositions(
                    availability: SubtensorPallet.StakeAvailability(available: 99_995_000_000)
                )
            )
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU19_SellBelowMinimumOutBlocked() {
        scenario({ makeUnstakeSetup(netuid: HarnessFixture.netuid) }) { m in
            prepareUnstakeSubnet(m, amount: Decimal(string: "0.005")!)
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testU20_RootFullExitOfTwoHotkeysInitiated() {
        scenario({ makeUnstakeSetup(netuid: SubtensorPallet.rootNetuid) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("two positions") { m.output.didReceivePositions(HarnessFixture.rootGroupPositions()) }
            step("inputs without fee") {
                deliverUnstakeInputs(m, hotkeys: [HarnessFixture.validatorA, HarnessFixture.validatorB], fee: false)
            }
            step("amount") { m.presenterEntry.updateAmount(20) }
            step("fee") { m.output.didReceiveFee(HarnessFixture.fee) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }
}
