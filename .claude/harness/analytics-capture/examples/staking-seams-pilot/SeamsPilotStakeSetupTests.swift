// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func testS1_QuickPickRootEntryLeft() {
        scenario({ makeStakeSetup(mode: .rootDetails, presentation: .quickPickRoot) }) { m in
            step("setup") { m.presenterEntry.setup() }
        }
    }

    func testS2_QuickPickVisitResolvesSubnetThenLeft() {
        scenario({ makeStakeSetup(mode: .quickPick(.poolSize), quickPick: .poolSize) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("quick pick snapshot") {
                m.output.didReceiveQuickPickSnapshot(.success(HarnessFixture.quickPickSnapshot))
            }
        }
    }

    func testS3_ZeroBalanceBlockedOnceThenLeft() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("zero balance") { m.output.didReceiveAssetBalance(HarnessFixture.balance(0)) }
            step("price") { m.output.didReceivePrice(HarnessFixture.price) }
        }
    }

    func testS4_RootPresetValidatorInitiatedAfterChildPushes() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            presetStakeSetupValidator(m, on: HarnessFixture.rootRef, netuid: SubtensorPallet.rootNetuid)
            step("show all subnets") { m.presenterEntry.showAllSubnets() }
            step("select validator") { m.presenterEntry.selectValidator() }
            XCTAssertEqual(m.wireframe?.subnetListPushes, 1)
            XCTAssertEqual(m.wireframe?.validatorSelections, 1)
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testS5_RootManuallyPickedValidatorInitiated() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            presetStakeSetupValidator(m, on: HarnessFixture.rootRef, netuid: SubtensorPallet.rootNetuid)
            step("select validator") { m.presenterEntry.selectValidator() }
            step("validator picked in child") {
                m.wireframe?.validatorSelectDelegate?.didSelectValidator(
                    HarnessFixture.validatorItem(HarnessFixture.validatorB, netuid: SubtensorPallet.rootNetuid),
                    for: .root
                )
            }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testS6_AddStakeExistingHotkeyInitiated() {
        let position = HarnessFixture.position(HarnessFixture.validatorA, netuid: 0, alpha: 5 * HarnessFixture.tao)

        scenario({ makeStakeSetup(mode: .addStake(position: position)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.positions([position])) }
            step("locked validator") {
                m.output.didReceiveValidator(
                    HarnessFixture.validatorItem(HarnessFixture.validatorA, netuid: SubtensorPallet.rootNetuid),
                    on: HarnessFixture.rootRef
                )
            }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testS7_RateUpdatedConfirmedThenRateUpdatedDropped() {
        scenario({ makeSubnetStakeSetup() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("quote and shield") { deliverStakeSetupQuote(m, HarnessFixture.buyQuote()) }
            step("proceed") { m.presenterEntry.proceed() }
            step("validating quote moved") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote(spot: HarnessFixture.movedSpot)))
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap confirm") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
            step("proceed") { m.presenterEntry.proceed() }
            step("validating quote moved again") {
                resolveValidatingQuote(
                    m.interactor,
                    .success(HarnessFixture.buyQuote(spot: HarnessFixture.secondMovedSpot))
                )
            }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testS8_RootBelowMinStakeThenLeft() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            presetStakeSetupValidator(m, on: HarnessFixture.rootRef, netuid: SubtensorPallet.rootNetuid)
            step("inputs") {
                deliverStakeSetupInputs(m, amount: 0.5, preflight: HarnessFixture.preflight(minStake: HarnessFixture.tao))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testS9_QuickPickReplacedBySubnetSelectThenLeft() {
        scenario({ makeStakeSetup(mode: .quickPick(.poolSize), quickPick: .poolSize) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("show all subnets") { m.presenterEntry.showAllSubnets() }
            step("subnet picked in child") {
                m.wireframe?.subnetSelectDelegate?.didSelectStakeTarget(
                    HarnessFixture.subnetTarget,
                    validator: nil,
                    recommendedHotkey: HarnessFixture.validatorA
                )
            }
            XCTAssertEqual(m.wireframe?.subnetListPushes, 1)
        }
    }

    func testS10_RecommendationFailureRetriedThenFailsAgain() {
        scenario({ makeStakeSetup(mode: .subnetPick(target: HarnessFixture.subnetTarget, validator: nil)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.positions([])) }
            step("recommendation failure") {
                m.output.didFailValidator(HarnessFixture.serverError, on: HarnessFixture.subnetRef)
            }
            step("retry") { m.presenterEntry.retry() }
            XCTAssertEqual(m.interactor?.calls.last, "presetValidator")
            step("recommendation failure") {
                m.output.didFailValidator(HarnessFixture.serverError, on: HarnessFixture.subnetRef)
            }
        }
    }

    func testS11_BuyMoreSubnetFailureRetried() {
        let position = HarnessFixture.position(
            HarnessFixture.validatorA,
            netuid: HarnessFixture.netuid,
            alpha: 10 * HarnessFixture.tao
        )

        scenario({ makeStakeSetup(mode: .buyMore(position: position)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("subnet failure") { m.output.didFailSubnet(HarnessFixture.networkError) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "loadSubnet")
        }
    }

    func testS12_NovaFeeUnavailableThenProceedBlocked() {
        scenario({ makeSubnetStakeSetup() }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("quote and shield") { deliverStakeSetupQuote(m, HarnessFixture.buyQuote()) }
            step("nova fee unavailable") {
                m.output.didReceiveBaseError(.feeFailed(SubtensorOperationError.novaFeeUnavailable))
            }
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
        }
    }

    func testS13_PriceImpactProceededThenOrderTooLargeThenQuoteMissing() {
        let tolerance = HarnessFixture.wideTolerance

        scenario({ makeSubnetStakeSetup(slippage: tolerance) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("quote and shield") {
                deliverStakeSetupQuote(m, HarnessFixture.buyQuote(impactPercent: 1, tolerance: tolerance))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("tap proceed") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.pendingValidatingQuotes, 1)
            step("quote outside its own limit") {
                m.output.didReceiveQuote(HarnessFixture.buyQuote(impactPercent: 4, tolerance: tolerance))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("amount changed and shield") {
                m.presenterEntry.updateAmount(Decimal(string: "2.5"))
                deliverShield(m.output, m.interactor, available: false)
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testS14_RootFeeReserveViolatedThenLeft() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            presetStakeSetupValidator(m, on: HarnessFixture.rootRef, netuid: SubtensorPallet.rootNetuid)
            step("inputs") { deliverStakeSetupInputs(m, amount: Decimal(string: "9.995")!) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testS15_RootFeeFailureRetried() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("fee failure") { m.output.didReceiveBaseError(.feeFailed(HarnessFixture.networkError)) }
            step("tap retry") { m.wireframe?.alerts.tapPrimary() }
            XCTAssertEqual(m.interactor?.calls.last, "estimateShieldQuote")
        }
    }

    func testS16_RecommendationDeviceBoundThenRejected() {
        scenario({ makeStakeSetup(mode: .subnetPick(target: HarnessFixture.subnetTarget, validator: nil)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("positions") { m.output.didReceivePositions(HarnessFixture.positions([])) }
            step("recommendation failure device bound") {
                m.output.didFailValidator(BittensorApiError.deviceBound(requestId: nil), on: HarnessFixture.subnetRef)
            }
            step("retry") { m.presenterEntry.retry() }
            step("recommendation failure rejected") {
                m.output.didFailValidator(
                    BittensorApiError.rejected(code: nil, requestId: nil),
                    on: HarnessFixture.subnetRef
                )
            }
        }
    }

    func testS17_RootFeeMissingThenBothBalanceChecks() {
        scenario({ makeStakeSetup(mode: .rootDetails) }) { m in
            step("setup") { m.presenterEntry.setup() }
            presetStakeSetupValidator(m, on: HarnessFixture.rootRef, netuid: SubtensorPallet.rootNetuid)
            step("inputs without fee") { deliverStakeSetupInputs(m, amount: 2, fee: false) }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("fee and balance below amount") {
                m.output.didReceiveFee(HarnessFixture.fee)
                m.output.didReceiveAssetBalance(HarnessFixture.balance(HarnessFixture.tao))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            step("balance covers amount but not fee") {
                m.output.didReceiveAssetBalance(HarnessFixture.balance(2 * HarnessFixture.tao + 500_000))
            }
            step("proceed") { m.presenterEntry.proceed() }
            XCTAssertNotNil(m.wireframe?.alerts.current)
            step("drop alert") { m.wireframe?.alerts.drop() }
            XCTAssertEqual(m.wireframe?.confirmations, 0)
        }
    }

    func testS18_BuyMoreInitiated() {
        let position = HarnessFixture.position(
            HarnessFixture.validatorA,
            netuid: HarnessFixture.netuid,
            alpha: 10 * HarnessFixture.tao
        )

        scenario({ makeStakeSetup(mode: .buyMore(position: position)) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("subnet") { m.output.didReceiveSubnet(HarnessFixture.subnetTarget) }
            step("locked validator") {
                m.output.didReceiveValidator(
                    HarnessFixture.validatorItem(HarnessFixture.validatorA, netuid: HarnessFixture.netuid),
                    on: HarnessFixture.subnetRef
                )
            }
            step("inputs") { deliverStakeSetupInputs(m, amount: 2) }
            step("quote and shield") { deliverStakeSetupQuote(m, HarnessFixture.buyQuote()) }
            step("proceed") { m.presenterEntry.proceed() }
            step("validating quote verified") {
                resolveValidatingQuote(m.interactor, .success(HarnessFixture.buyQuote()))
            }
            XCTAssertEqual(m.wireframe?.confirmations, 1)
        }
    }

    func testS19_QuickPickApyResolvesSubnetThenLeft() {
        scenario({ makeStakeSetup(mode: .quickPick(.apy), quickPick: .apy) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("quick pick snapshot") {
                m.output.didReceiveQuickPickSnapshot(.success(HarnessFixture.quickPickSnapshot))
            }
        }
    }

    func testS20_QuickPickAgeResolvesSubnetThenLeft() {
        scenario({ makeStakeSetup(mode: .quickPick(.age), quickPick: .age) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("quick pick snapshot") {
                m.output.didReceiveQuickPickSnapshot(.success(HarnessFixture.quickPickSnapshot))
            }
        }
    }

    func testS21_QuickPickRootEntryShowsSubnetsThenValidatorsWithChildRecommendation() {
        scenario({ makeStakeSetup(mode: .rootDetails, presentation: .quickPickRoot) }) { m in
            step("setup") { m.presenterEntry.setup() }
            step("show all subnets") { m.presenterEntry.showAllSubnets() }
            step("subnet picked in child") {
                m.wireframe?.subnetSelectDelegate?.didSelectStakeTarget(
                    HarnessFixture.subnetTarget,
                    validator: nil,
                    recommendedHotkey: HarnessFixture.validatorB
                )
            }
            step("select validator") { m.presenterEntry.selectValidator() }
            XCTAssertEqual(m.wireframe?.subnetListPushes, 1)
            XCTAssertEqual(m.wireframe?.validatorSelections, 1)
        }
    }
}
