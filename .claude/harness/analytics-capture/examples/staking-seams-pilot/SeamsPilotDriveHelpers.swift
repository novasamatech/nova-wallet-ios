// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import XCTest
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    enum HarnessShield {
        case available
        case unavailable
    }

    func deliverStartStakingInputs(_ m: StartStakingHarness, fee: Bool = true) {
        m.output.didReceive(price: HarnessFixture.price)

        if fee {
            m.output.didReceive(fee: HarnessFixture.fee)
        }

        m.output.didReceive(assetBalance: HarnessFixture.balance(10 * HarnessFixture.tao))
        m.output.didReceive(restrictions: HarnessFixture.restrictions)
    }

    func deliverConfirmInputs(
        _ m: ConfirmHarness,
        fee: Bool = true,
        preflight: Bool = true,
        balance: Balance = 10 * HarnessFixture.tao
    ) {
        m.output.didReceiveAssetBalance(HarnessFixture.balance(balance))
        m.output.didReceivePrice(HarnessFixture.price)
        m.output.didReceiveExistentialDeposit(HarnessFixture.existentialDeposit)

        if preflight {
            m.output.didReceivePreflight(HarnessFixture.preflight())
        }

        if fee {
            m.output.didReceiveFee(HarnessFixture.fee)
        }
    }

    func prepareConfirmSubnet(_ m: ConfirmHarness, shield: HarnessShield, fee: Bool = true) {
        step("setup") { m.presenterEntry.setup() }
        step(fee ? "inputs" : "inputs without fee") { deliverConfirmInputs(m, fee: fee) }
        step(shield == .available ? "shield available" : "shield unavailable") { deliverConfirmShield(m, shield) }
    }

    func prepareConfirmSell(_ m: ConfirmHarness, shield: HarnessShield, fee: Bool = true) {
        step("setup") { m.presenterEntry.setup() }
        step(fee ? "inputs" : "inputs without fee") { deliverConfirmInputs(m, fee: fee) }
        step("positions") { m.output.didReceivePositions(HarnessFixture.subnetPositions()) }
        step(shield == .available ? "shield available" : "shield unavailable") { deliverConfirmShield(m, shield) }
    }

    func deliverConfirmShield(_ m: ConfirmHarness, _ shield: HarnessShield) {
        deliverShield(m.output, m.interactor, available: shield == .available)
    }

    func presetStakeSetupValidator(_ m: StakeSetupHarness, on ref: SubtensorSubnetRef, netuid: UInt16) {
        step("positions") { m.output.didReceivePositions(HarnessFixture.positions([])) }
        XCTAssertEqual(m.interactor?.calls.last, "presetValidator")
        step("preset validator") {
            m.output.didReceiveValidator(HarnessFixture.validatorItem(HarnessFixture.validatorA, netuid: netuid), on: ref)
        }
    }

    func deliverStakeSetupInputs(
        _ m: StakeSetupHarness,
        amount: Decimal,
        preflight: SubtensorPreflight = HarnessFixture.preflight(),
        fee: Bool = true
    ) {
        m.output.didReceiveAssetBalance(HarnessFixture.balance(10 * HarnessFixture.tao))
        m.output.didReceivePrice(HarnessFixture.price)
        m.output.didReceiveExistentialDeposit(HarnessFixture.existentialDeposit)
        m.output.didReceivePreflight(preflight)
        m.presenterEntry.updateAmount(amount)

        if fee {
            m.output.didReceiveFee(HarnessFixture.fee)
        }
    }

    func deliverStakeSetupQuote(_ m: StakeSetupHarness, _ quote: SubtensorTradeQuote) {
        m.output.didReceiveQuote(quote)
        deliverShield(m.output, m.interactor, available: false)
    }

    func deliverUnstakeInputs(
        _ m: UnstakeSetupHarness,
        hotkeys: [AccountId] = [HarnessFixture.validatorA],
        preflight: SubtensorPreflight = HarnessFixture.preflight(),
        balance: Balance = 10 * HarnessFixture.tao,
        fee: Bool = true
    ) {
        m.output.didReceiveGroupHotkeys(
            hotkeys.reduce(into: [:]) { $0[$1] = SubtensorGroupHotkeyInfo(owner: nil, collateral: 0) }
        )
        m.output.didReceivePreflight(preflight)
        m.output.didReceiveAssetBalance(HarnessFixture.balance(balance))
        m.output.didReceiveExistentialDeposit(HarnessFixture.existentialDeposit)
        m.output.didReceivePrice(HarnessFixture.price)

        if fee {
            m.output.didReceiveFee(HarnessFixture.fee)
        }
    }

    func prepareUnstakeSubnet(
        _ m: UnstakeSetupHarness,
        amount: Decimal,
        fee: Bool = true,
        positions: Multistaking.SubtensorState = HarnessFixture.subnetPositions(),
        quote: SubtensorTradeQuote? = nil
    ) {
        let alpha = amount.toSubstrateAmount(precision: Int16(HarnessFixture.precision)) ?? 0

        step("setup") { m.presenterEntry.setup() }
        step("subnets info") { m.output.didReceiveSubnetsInfo(HarnessFixture.subnetsInfo) }
        step("positions") { m.output.didReceivePositions(positions) }
        step(fee ? "inputs" : "inputs without fee") { deliverUnstakeInputs(m, fee: fee) }
        step("amount") { m.presenterEntry.updateAmount(amount) }
        step("quote and shield") {
            m.output.didReceiveQuote(quote ?? HarnessFixture.sellQuote(alpha: alpha))
            deliverShield(m.output, m.interactor, available: false)
        }
    }

    func deliverClaimInputs(_ m: ClaimRewardsHarness, balance: Balance = 10 * HarnessFixture.tao) {
        m.output.didReceiveFee(HarnessFixture.fee)
        m.output.didReceivePreflight(HarnessFixture.preflight())
        m.output.didReceiveAssetBalance(HarnessFixture.balance(balance))
        m.output.didReceiveExistentialDeposit(HarnessFixture.existentialDeposit)
    }


    func resolveValidatingQuote(
        _ interactor: HarnessSubtensorInteractor?,
        _ result: Result<SubtensorTradeQuote, Error>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let interactor, interactor.pendingValidatingQuotes > 0 else {
            XCTFail("no validating quote request", file: file, line: line)
            return
        }

        interactor.completeValidatingQuote(with: result)
        drainMainQueue()
    }

    func deliverShield(
        _ output: SubtensorBaseInteractorOutputProtocol,
        _ interactor: HarnessSubtensorInteractor?,
        available: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let operation = interactor?.lastShieldQuoteOperation else {
            XCTFail("no shield quote request", file: file, line: line)
            return
        }

        output.didReceiveShieldQuote(available ? HarnessFixture.shieldQuote(for: operation) : nil, for: operation)
    }
}
