// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
@testable import novawallet

extension HarnessFixture {
    static func position(_ hotkey: AccountId, netuid: UInt16, alpha: Balance) -> SubtensorPosition {
        SubtensorPosition(hotkey: hotkey, netuid: netuid, stakeAlpha: alpha, isRegistered: true)
    }

    static func positions(
        _ entries: [SubtensorPosition],
        availability: [UInt16: SubtensorPallet.StakeAvailability] = [:],
        previews: [SubtensorRootClaimPreview] = []
    ) -> Multistaking.SubtensorState {
        Multistaking.SubtensorState(positions: entries, availability: availability, rootClaimPreviews: previews)
    }

    static func rootPositions(
        alpha: Balance = 10 * tao,
        availability: SubtensorPallet.StakeAvailability? = nil
    ) -> Multistaking.SubtensorState {
        positions(
            [position(validatorA, netuid: SubtensorPallet.rootNetuid, alpha: alpha)],
            availability: availability.map { [SubtensorPallet.rootNetuid: $0] } ?? [:]
        )
    }

    static func rootGroupPositions() -> Multistaking.SubtensorState {
        positions([
            position(validatorA, netuid: SubtensorPallet.rootNetuid, alpha: 10 * tao),
            position(validatorB, netuid: SubtensorPallet.rootNetuid, alpha: 10 * tao)
        ])
    }

    static func subnetPositions(availability: SubtensorPallet.StakeAvailability? = nil) -> Multistaking.SubtensorState {
        positions(
            [position(validatorA, netuid: netuid, alpha: 100 * tao)],
            availability: availability.map { [netuid: $0] } ?? [:]
        )
    }

    static func claimPreview(redeemable: Balance) -> SubtensorRootClaimPreview {
        SubtensorRootClaimPreview(hotkey: validatorA, redeemable: redeemable, forfeitedEstimate: 0, minimumClaim: tao / 10)
    }

    static func claimPositions(redeemable: Balance) -> Multistaking.SubtensorState {
        positions(
            [position(validatorA, netuid: SubtensorPallet.rootNetuid, alpha: 10 * tao)],
            previews: [claimPreview(redeemable: redeemable)]
        )
    }

    static func claimModel(accountType: MetaAccountModelType) -> SubtensorClaimRewardsModel {
        SubtensorClaimRewardsModel(
            account: account(accountType),
            validator: confirmValidator(validatorA),
            shownPreview: claimPreview(redeemable: tao)
        )
    }

    static func rootStakeModel(
        origin: SubtensorOperationOrigin = .newPosition,
        accountType: MetaAccountModelType = .secrets
    ) -> SubtensorConfirmModel {
        SubtensorConfirmModel(
            origin: origin,
            account: account(accountType),
            target: .root,
            validator: confirmValidator(validatorA),
            mode: .stake(amount: 2 * tao),
            tolerance: nil,
            acknowledgedQuote: nil
        )
    }

    static func subnetStakeModel(
        origin: SubtensorOperationOrigin = .newPosition,
        tolerance: BigRational = tolerance,
        acknowledged: SubtensorTradeQuote? = nil
    ) -> SubtensorConfirmModel {
        SubtensorConfirmModel(
            origin: origin,
            account: account(),
            target: subnetTarget,
            validator: confirmValidator(validatorA),
            mode: .stake(amount: 2 * tao),
            tolerance: tolerance,
            acknowledgedQuote: acknowledged ?? buyQuote(tolerance: tolerance)
        )
    }

    static func unstakeModel(netuid: UInt16, alpha: Balance) -> SubtensorUnstakeModel {
        SubtensorUnstakeModel(
            netuid: netuid,
            plan: SubtensorUnstakePlan(exits: [], partials: [SubtensorUnstakeSlice(hotkey: validatorA, alpha: alpha)]),
            groupHotkeys: [validatorA: SubtensorGroupHotkeyInfo(owner: nil, collateral: 0)]
        )
    }

    static func subnetSellModel(alpha: Balance = 99_990_000_000) -> SubtensorConfirmModel {
        sellModel(alpha: alpha, tolerance: tolerance, acknowledged: sellQuote(alpha: alpha))
    }

    static func sellModel(
        alpha: Balance,
        tolerance: BigRational,
        acknowledged: SubtensorTradeQuote?,
        shieldFallback: Bool = false
    ) -> SubtensorConfirmModel {
        SubtensorConfirmModel(
            origin: .sell,
            account: account(),
            target: subnetTarget,
            validator: confirmValidator(validatorA),
            mode: .unstake(unstakeModel(netuid: netuid, alpha: alpha)),
            tolerance: tolerance,
            acknowledgedQuote: acknowledged,
            isShieldQuoteFallback: shieldFallback
        )
    }

    static func rootUnstakeModel(alpha: Balance) -> SubtensorConfirmModel {
        SubtensorConfirmModel(
            origin: .unstake,
            account: account(),
            target: .root,
            validator: confirmValidator(validatorA),
            mode: .unstake(unstakeModel(netuid: SubtensorPallet.rootNetuid, alpha: alpha)),
            tolerance: nil,
            acknowledgedQuote: nil
        )
    }

    static func buyQuote(
        grossTao: Balance = 2 * tao,
        spot: Balance = spot,
        impactPercent: Balance = 0,
        tolerance: BigRational = tolerance
    ) -> SubtensorTradeQuote {
        let novaFee = SubtensorNovaFee(amount: grossTao * 3 / 1000, beneficiary: beneficiary)
        let net = grossTao - novaFee.amount
        let alpha = net * SubtensorPallet.alphaPriceScale * 100 / (spot * (100 + impactPercent))

        let quote = SubtensorQuote(
            args: SubtensorQuoteArgs(netuid: netuid, direction: .stake(taoIn: net)),
            sim: SubtensorPallet.SimSwapResult(taoAmount: net, alphaAmount: alpha, taoFee: 0, alphaFee: 0),
            spotPrice: spot,
            feeRate: 0
        )

        let limitPrice = try! SubtensorLimitPriceCalculator.buyLimit(spot: spot, tolerance: tolerance)
        let minimumAlphaOut = net * SubtensorPallet.alphaPriceScale / limitPrice

        return SubtensorTradeQuote(
            quote: quote,
            amountIn: grossTao,
            novaFee: novaFee,
            novaFeeRate: novaFeeRate,
            expectedOut: quote.expectedOut,
            swapMinimumOut: minimumAlphaOut,
            minimumOut: minimumAlphaOut,
            limitPrice: limitPrice
        )
    }

    static func sellQuote(
        alpha: Balance,
        spot: Balance = spot,
        impactPercent: Balance = 0,
        tolerance: BigRational = tolerance
    ) -> SubtensorTradeQuote {
        let taoOut = alpha * spot * (100 - impactPercent) / 100 / SubtensorPallet.alphaPriceScale

        let quote = SubtensorQuote(
            args: SubtensorQuoteArgs(netuid: netuid, direction: .unstake(alphaIn: alpha)),
            sim: SubtensorPallet.SimSwapResult(taoAmount: taoOut, alphaAmount: alpha, taoFee: 0, alphaFee: 0),
            spotPrice: spot,
            feeRate: 0
        )

        let novaFee = SubtensorNovaFee(amount: taoOut * 3 / 1000, beneficiary: beneficiary)
        let limitPrice = try! SubtensorLimitPriceCalculator.sellLimit(spot: spot, tolerance: tolerance)

        let minimumTaoOut = try! SubtensorTradeQuoteOperationFactory.sellSwapMinimumOut(
            alpha: alpha,
            feeRate: 0,
            limitPrice: limitPrice
        )

        return SubtensorTradeQuote(
            quote: quote,
            amountIn: alpha,
            novaFee: novaFee,
            novaFeeRate: novaFeeRate,
            expectedOut: taoOut - novaFee.amount,
            swapMinimumOut: minimumTaoOut,
            minimumOut: minimumTaoOut - novaFee.amount,
            limitPrice: limitPrice
        )
    }

    static func shieldQuote(for operation: SubtensorOperation) -> SubtensorShieldQuote {
        SubtensorShieldQuote(operation: operation, innerFee: fee, carrierFee: fee)
    }
}
