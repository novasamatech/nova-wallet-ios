import Foundation

protocol SwapIssueViewModelFactoryProtocol {
    func detectIssues(in model: SwapIssueCheckParams, locale: Locale) -> [SwapSetupViewIssue]
}

final class SwapIssueViewModelFactory {
    let balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol

    init(balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol) {
        self.balanceViewModelFactoryFacade = balanceViewModelFactoryFacade
    }

    func detectZeroBalance(in model: SwapIssueCheckParams) -> SwapSetupViewIssue? {
        if let balance = model.payAssetBalance?.transferable, balance == 0 {
            return .zeroBalance
        } else {
            return nil
        }
    }

    func detectZeroReceiveAmount(in model: SwapIssueCheckParams) -> SwapSetupViewIssue? {
        if let receiveAmount = model.receiveAmount, receiveAmount == 0 {
            return .zeroReceiveAmount
        } else {
            return nil
        }
    }

    func detectInsufficientBalance(in model: SwapIssueCheckParams) -> SwapSetupViewIssue? {
        if model.isPayAmountHidden {
            return model.payAssetBalance?.transferable == 0 ? .insufficientBalance : nil
        }

        guard
            let payAmount = model.payAmount,
            payAmount > 0,
            let payChainAsset = model.payChainAsset,
            let transferable = model.payAssetBalance?.transferable
        else {
            return nil
        }

        let assetDisplayInfo = payChainAsset.assetDisplayInfo
        let balance = transferable.decimal(assetInfo: assetDisplayInfo)
        let fee = model.fee?.totalFeeInAssetIn(payChainAsset).decimal(assetInfo: assetDisplayInfo) ?? 0

        if payAmount + fee > balance {
            return .insufficientBalance
        }

        return model.isFeePending && model.wasShowingInsufficientBalance ? .insufficientBalance : nil
    }

    func detectMinBalanceViolationOnReceive(in model: SwapIssueCheckParams, locale: Locale) -> SwapSetupViewIssue? {
        guard
            let receiveChainAsset = model.receiveChainAsset,
            let receiveAmount = model.receiveAmount,
            let minBalance = model.receiveAssetExistense?.minBalance.decimal(
                precision: receiveChainAsset.asset.precision
            ),
            let beforeSwapBalance = model.receiveAssetBalance?.balanceCountingEd.decimal(
                precision: receiveChainAsset.asset.precision
            ) else {
            return nil
        }

        guard beforeSwapBalance + receiveAmount < minBalance else {
            return nil
        }

        let minBalanceString = balanceViewModelFactoryFacade.amountFromValue(
            targetAssetInfo: receiveChainAsset.assetDisplayInfo,
            value: minBalance
        ).value(for: locale)

        return .minBalanceViolation(minBalanceString)
    }

    func detectNoLiquidity(in model: SwapIssueCheckParams, locale: Locale) -> SwapSetupViewIssue? {
        switch model.quoteFailure {
        case .noLiquidity:
            return .noLiqudity
        case .noRoute, .fetchFailed:
            return .quoteUnavailable
        case let .exchangerLimits(error):
            return balanceViewModelFactoryFacade.exchangerLimitText(
                for: error,
                payChainAssetId: model.payChainAsset?.chainAssetId,
                locale: locale
            ).map { .exchangerLimit($0) }
        case .exchangerRegionRefused:
            return .exchangerRegionRefused
        case .none:
            return nil
        }
    }
}

extension SwapIssueViewModelFactory: SwapIssueViewModelFactoryProtocol {
    func detectIssues(in model: SwapIssueCheckParams, locale: Locale) -> [SwapSetupViewIssue] {
        let quoteIssue = detectNoLiquidity(in: model, locale: locale)

        let balanceIssue = quoteIssue?.isExchangerLimit == true ? nil : detectInsufficientBalance(in: model)

        return [
            detectZeroBalance(in: model),
            detectZeroReceiveAmount(in: model),
            balanceIssue,
            detectMinBalanceViolationOnReceive(in: model, locale: locale),
            quoteIssue
        ].compactMap { $0 }
    }
}

extension BalanceViewModelFactoryFacadeProtocol {
    func exchangerLimitText(for error: ExchangerQuoteError, payChainAssetId: ChainAssetId?, locale: Locale) -> String? {
        guard case let .outOfRange(reason, limits, payAsset) = error else {
            return nil
        }

        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let assetInfo = payAsset.assetDisplayInfo
        let depositNetwork = payAsset.chainAssetId == payChainAssetId ? nil : payAsset.chain.name

        switch (reason, limits.max) {
        case (.belowMinimum, _):
            let amount = amountFromValue(
                targetAssetInfo: assetInfo,
                value: limits.min.decimal(assetInfo: assetInfo),
                roundingMode: .up
            ).value(for: locale)

            return depositNetwork.map { strings.swapsExchangerMinDeposit(amount, $0) }
                ?? strings.swapFailurePoolTradeMinimumMessage(amount)
        case let (.aboveMaximum, max?):
            let amount = amountFromValue(
                targetAssetInfo: assetInfo,
                value: max.decimal(assetInfo: assetInfo),
                roundingMode: .down
            ).value(for: locale)

            return depositNetwork.map { strings.swapsExchangerMaxDeposit(amount, $0) }
                ?? strings.swapsExchangerMaxAmount(amount)
        case (.aboveMaximum, nil):
            return strings.swapsExchangerAboveMaximum()
        }
    }
}
