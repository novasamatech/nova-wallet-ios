// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func testC1_RootFeeInProgressThenLowBalance() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs without fee") { deliverConfirmInputs(m, fee: false) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee and low balance") {
                m.output.didReceiveFee(HarnessFixture.fee)
                m.output.didReceiveAssetBalance(HarnessFixture.balance(HarnessFixture.tao))
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testC2_RootLeftWithoutConfirming() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
        }
    }

    func testC3_RootHandOff() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC4_WatchOnlyBlocked() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel(accountType: .watchOnly)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testC5_ValidatingQuoteMovesPriceThenFreshQuoteThenHandOff() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .unavailable)
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote moved") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)))
            }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("fresh quote") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.freshSpot)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.freshSpot)))
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC6_PriceMovedAcknowledgedThenHandOff() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.interactor?.pendingValidatingQuotes, 0)
            step("shield available") { deliverConfirmShield(m, .available) }
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)))
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC7_PriceMovesAgainAfterAcknowledgementThenHandOff() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            step("confirm") { m.presenterEntry.confirm() }
            step("shield available") { deliverConfirmShield(m, .available) }
            step("quote moved again") {
                m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.secondMovedSpot))
            }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("confirm") { m.presenterEntry.confirm() }
            step("shield available") { deliverConfirmShield(m, .available) }
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(
                    m.interactor,
                    .success(HarnessFixture.buyQuote(spot: HarnessFixture.secondMovedSpot))
                )
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC8_ShieldWaitingHoldsAcknowledgementThroughMissingFee() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            step("confirm") { m.presenterEntry.confirm() }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("shield available") { deliverConfirmShield(m, .available) }
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)))
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC8_ShieldUnavailableDoesNotHoldAcknowledgement() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .unavailable, fee: false)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee") { m.output.didReceiveFee(HarnessFixture.fee) }
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)))
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC9_NovaFeeUnavailableBlocksConfirm() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("nova fee unavailable") {
                m.output.didReceiveBaseError(.feeFailed(SubtensorOperationError.novaFeeUnavailable))
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC10_RootFeeFailureRetryThenFailsAgain() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "estimateShieldQuote")
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            XCTAssertNotNil(m.wireframe?.alerts.current)
        }
    }

    func testC11_SkippedFeeFailureThenPreflightRetry() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs without fee and preflight") { deliverConfirmInputs(m, fee: false, preflight: false) }
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee") { m.output.didReceiveFee(HarnessFixture.fee) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "refreshPreflight")
        }
    }

    func testC12_SellDustRemainderWarningDropped() {
        scenario({ makeConfirm(HarnessFixture.subnetSellModel()) }) { m in
            prepareConfirmSell(m, shield: .unavailable)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC13_ValidatingQuoteFailsWithLiquidity() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote failed") {
                resolveValidatingQuote(m.interactor, .failure(HarnessFixture.networkError))
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC14_BannerShownThenLeft() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
        }
    }

    func testC14_BannerAcknowledgedThenLeft() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, false)
        }
    }

    func testC14_WarningAlertDroppedThenLeft() {
        let quote = HarnessFixture.buyQuote(impactPercent: 1, tolerance: HarnessFixture.wideTolerance)

        scenario({
            makeConfirm(HarnessFixture.subnetStakeModel(tolerance: HarnessFixture.wideTolerance, acknowledged: quote))
        }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC15_SellStalePositionsHoldAcknowledgementThenHandOff() {
        let alpha = 10 * HarnessFixture.tao

        scenario({ makeConfirm(HarnessFixture.subnetSellModel(alpha: alpha)) }) { m in
            prepareConfirmSell(m, shield: .available)
            step("quote moved") {
                m.output.didReceiveQuote(HarnessFixture.sellQuote(alpha: alpha, spot: HarnessFixture.sellMovedSpot))
            }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("confirm") { m.presenterEntry.confirm() }
            step("positions sync failed") { m.output.didReceivePositionsSyncFailed(true) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("positions synced") { m.output.didReceivePositionsSyncFailed(false) }
            step("shield available") { deliverConfirmShield(m, .available) }
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(
                    m.interactor,
                    .success(HarnessFixture.sellQuote(alpha: alpha, spot: HarnessFixture.sellMovedSpot))
                )
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }
}
