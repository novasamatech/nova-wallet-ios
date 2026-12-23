// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func testC16_SameEndpointFailsTwiceReportedOnce() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee failure again") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("preflight failure on the same endpoint") {
                m.output.didReceiveBaseError(.preflightFailed(HarnessFixture.networkError))
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC17_BannerClosedByNovaFeeUnavailable() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("nova fee unavailable") {
                m.output.didReceiveBaseError(.feeFailed(SubtensorOperationError.novaFeeUnavailable))
            }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, false)
        }
    }

    func testC18_BannerClosedByQuoteFailure() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel()) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("quote moved") { m.output.didReceiveQuote(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, true)
            step("quote failed") { m.output.didReceiveBaseError(.quoteFailed(HarnessFixture.networkError)) }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, false)
        }
    }

    func testC19_ExistentialDepositFailureRetried() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel()) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("existential deposit failure") {
                m.output.didReceiveBaseError(.existentialDepositFailed(HarnessFixture.networkError))
            }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "loadExistentialDeposit")
        }
    }

    func testC20_SellPriceImpactProceededThenValidatingQuoteLiquidity() {
        let alpha = 10 * HarnessFixture.tao
        let tolerance = HarnessFixture.wideTolerance
        let quote = HarnessFixture.sellQuote(alpha: alpha, impactPercent: 1, tolerance: tolerance)

        scenario({
            makeConfirm(HarnessFixture.sellModel(alpha: alpha, tolerance: tolerance, acknowledged: quote))
        }) { m in
            prepareConfirmSell(m, shield: .unavailable)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap proceed") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.pendingValidatingQuotes, 1)
            step("validating quote failed") {
                resolveValidatingQuote(m.interactor, .failure(HarnessFixture.networkError))
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testC21_SellFeeMissingThenFeePayerShort() {
        scenario({ makeConfirm(HarnessFixture.subnetSellModel(alpha: 10 * HarnessFixture.tao)) }) { m in
            prepareConfirmSell(m, shield: .unavailable, fee: false)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee and balance short of fee plus deposit") {
                m.output.didReceiveFee(HarnessFixture.fee)
                m.output.didReceiveAssetBalance(HarnessFixture.balance(HarnessFixture.feeAmount + 100))
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.operationResults, 0)
        }
    }

    func testC22_SellWithoutAcknowledgedQuoteQuoteMissing() {
        scenario({
            makeConfirm(
                HarnessFixture.sellModel(
                    alpha: 10 * HarnessFixture.tao,
                    tolerance: HarnessFixture.tolerance,
                    acknowledged: nil,
                    shieldFallback: true
                )
            )
        }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("positions") { m.output.didReceivePositions(HarnessFixture.subnetPositions()) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC23_SellOrderTooLarge() {
        let alpha = 10 * HarnessFixture.tao

        scenario({ makeConfirm(HarnessFixture.subnetSellModel(alpha: alpha)) }) { m in
            prepareConfirmSell(m, shield: .unavailable)
            step("quote outside its own limit") {
                m.output.didReceiveQuote(
                    HarnessFixture.sellQuote(alpha: alpha, spot: HarnessFixture.sellRaisedSpot, impactPercent: 1)
                )
            }
            XCTAssertEqual(m.view.lastViewModel?.isPriceMoved, false)
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC24_RootUnstakeFeeFromPositionShort() {
        scenario({ makeConfirm(HarnessFixture.rootUnstakeModel(alpha: 400_000)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs with empty balance") { deliverConfirmInputs(m, balance: 0) }
            step("positions") {
                m.output.didReceivePositions(HarnessFixture.rootPositions(alpha: 500_000))
            }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testC25_AddStakeHandOff() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel(origin: .addStake)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverConfirmInputs(m) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC26_BuyMoreHandOff() {
        scenario({ makeConfirm(HarnessFixture.subnetStakeModel(origin: .buyMore)) }) { m in
            prepareConfirmSubnet(m, shield: .available)
            step("confirm") { m.presenterEntry.confirm() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote()))
            }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }

    func testC27_ClaimOriginFeeMissingThenHandOff() {
        scenario({ makeConfirm(HarnessFixture.rootStakeModel(origin: .claim)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs without fee") { deliverConfirmInputs(m, fee: false) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee") { m.output.didReceiveFee(HarnessFixture.fee) }
            step("confirm") { m.presenterEntry.confirm() }
            XCTAssertEqual(m.wireframe?.operationResults, 1)
        }
    }
}
