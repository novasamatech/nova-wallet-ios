import Foundation
import NovaModuleSeam

@ModuleSeam(refining: AlertPresentable.self, CommonRetryable.self, ErrorPresentable.self)
protocol SwapErrorPresentable: BaseErrorPresentable {
    func presentNotEnoughLiquidity(from view: ControllerBackedProtocol, locale: Locale?)

    func presentRateUpdated(
        from view: ControllerBackedProtocol,
        oldRate: String,
        newRate: String,
        onConfirm: @escaping () -> Void,
        locale: Locale?
    )

    func presentInsufficientBalance(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.InsufficientBalance,
        action: @escaping () -> Void,
        locale: Locale
    )

    func presentDustRemains(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.DustRemains,
        swapMaxAction: @escaping () -> Void,
        proceedAction: @escaping () -> Void,
        locale: Locale
    )

    func presentHighPriceDifference(
        from view: ControllerBackedProtocol?,
        difference: String,
        proceedAction: @escaping () -> Void,
        locale: Locale
    )

    func presentNoProviderForNonSufficientToken(
        from view: ControllerBackedProtocol,
        utilityMinBalance: String,
        token: String,
        network: String,
        locale: Locale
    )

    func presentMinBalanceViolatedToReceive(
        from view: ControllerBackedProtocol,
        minBalance: String,
        locale: Locale
    )

    func presentMinBalanceViolatedAfterOperation(
        from view: ControllerBackedProtocol,
        minBalance: String,
        locale: Locale
    )

    func presentIntemediateAmountBelowMinimum(
        from view: ControllerBackedProtocol,
        amount: String,
        minAmount: String,
        locale: Locale
    )

    func presentPoolTradeLimit(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.PoolTradeLimit,
        applyAction: @escaping () -> Void,
        locale: Locale
    )

    func presentPoolTradeMinimum(
        from view: ControllerBackedProtocol?,
        minAmount: String?,
        locale: Locale
    )

    func presentMinBalanceUnavailable(
        from view: ControllerBackedProtocol,
        retryAction: @escaping () -> Void,
        locale: Locale
    )

    func presentCollateralInUse(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.CollateralInUse,
        locale: Locale
    )
}

extension SwapErrorPresentable where Self: AlertPresentable & CommonRetryable {
    func presentMinBalanceUnavailable(
        from view: ControllerBackedProtocol,
        retryAction: @escaping () -> Void,
        locale: Locale
    ) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        presentRequestStatus(
            on: view,
            title: strings.commonErrorGeneralTitle(),
            message: strings.commonRequestRetry(),
            cancelAction: strings.commonClose(),
            locale: locale,
            retryAction: retryAction
        )
    }
}

extension SwapErrorPresentable where Self: AlertPresentable & ErrorPresentable {
    func presentNotEnoughLiquidity(from view: ControllerBackedProtocol, locale: Locale?) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapsSetupErrorNotEnoughLiquidityTitle()
        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: nil, title: title, closeAction: closeAction, from: view)
    }

    func presentRateUpdated(
        from view: ControllerBackedProtocol,
        oldRate: String,
        newRate: String,
        onConfirm: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapsErrorRateWasUpdatedTitle()
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapsErrorRateWasUpdatedMessage(
            oldRate,
            newRate
        )

        let cancelAction = AlertPresentableAction(
            title: R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.commonCancel()
        )

        let confirmAction = AlertPresentableAction(
            title: R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.commonConfirm(),
            handler: onConfirm
        )

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [cancelAction, confirmAction],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentNoProviderForNonSufficientToken(
        from view: ControllerBackedProtocol,
        utilityMinBalance: String,
        token: String,
        network: String,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonErrorGeneralTitle()

        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapFailureCannotReceiveInsufficientAssetOut(
            utilityMinBalance,
            network,
            token
        )

        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMinBalanceViolatedToReceive(
        from view: ControllerBackedProtocol,
        minBalance: String,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonErrorGeneralTitle()
        let message = R.string(preferredLanguages: locale.rLanguages).localizable.commonReceiveAtLeastEdError(
            minBalance
        )
        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMinBalanceViolatedAfterOperation(
        from view: ControllerBackedProtocol,
        minBalance: String,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonErrorGeneralTitle()
        let message = R.string(preferredLanguages: locale.rLanguages).localizable.swapDeliveryFeeErrorMessage(
            minBalance
        )
        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentInsufficientBalance(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.InsufficientBalance,
        action: @escaping () -> Void,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonInsufficientBalance()
        let message: String

        switch reason {
        case let .dueFeePayAsset(value):
            message = R.string(preferredLanguages: locale.rLanguages).localizable.commonNotEnoughToPayFeeMessage(
                value.fee,
                value.available
            )
        case let .dueFeeNativeAsset(value):
            message = R.string(preferredLanguages: locale.rLanguages).localizable.commonNotEnoughToPayFeeMessage(
                value.fee,
                value.available
            )
        case let .dueConsumers(value):
            message = R.string(preferredLanguages: locale.rLanguages).localizable.swapsViolatingConsumersMessage(
                value.minBalance,
                value.fee
            )
        }

        let cancelAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonCancel()
        )

        let swapAllAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonSwapMax(),
            handler: action
        )

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [cancelAction, swapAllAction],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentDustRemains(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.DustRemains,
        swapMaxAction: @escaping () -> Void,
        proceedAction: @escaping () -> Void,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonDustRemainsTitle()
        let message: String

        switch reason {
        case let .dueSwap(value):
            message = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.swapsDustRemainsFeeNativeAssetMessage(
                value.minBalance,
                value.remaining
            )
        }

        let proceedAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonProceed(),
            handler: proceedAction
        )

        let swapAllAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonSwapMax(),
            handler: swapMaxAction
        )

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [proceedAction, swapAllAction],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentHighPriceDifference(
        from view: ControllerBackedProtocol?,
        difference: String,
        proceedAction: @escaping () -> Void,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.swapsMaxPriceDiffErrorTitle(difference)
        let message = R.string(preferredLanguages: locale.rLanguages).localizable.swapsMaxPriceDiffErrorMessage()

        let continueAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonProceed(),
            style: .destructive,
            handler: proceedAction
        )

        let cancelAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonCancel()
        )

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [cancelAction, continueAction],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentPoolTradeLimit(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.PoolTradeLimit,
        applyAction: @escaping () -> Void,
        locale: Locale
    ) {
        guard let applyTitle = reason.applyTitle else {
            let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

            present(message: reason.message, title: reason.title, closeAction: closeAction, from: view)

            return
        }

        let cancelAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonCancel()
        )

        let applyMaxAction = AlertPresentableAction(title: applyTitle, handler: applyAction)

        let viewModel = AlertPresentableViewModel(
            title: reason.title,
            message: reason.message,
            actions: [cancelAction, applyMaxAction],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentPoolTradeMinimum(
        from view: ControllerBackedProtocol?,
        minAmount: String?,
        locale: Locale
    ) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        let message = minAmount.map { strings.swapFailurePoolTradeMinimumMessage($0) }
            ?? strings.swapFailurePoolTradeMinimumRouteMessage()

        present(
            message: message,
            title: strings.swapFailurePoolTradeMinimumTitle(),
            closeAction: strings.commonClose(),
            from: view
        )
    }

    func presentCollateralInUse(
        from view: ControllerBackedProtocol?,
        reason: SwapDisplayError.CollateralInUse,
        locale: Locale
    ) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        let message = switch reason {
        case let .partiallyAvailable(amount):
            strings.swapFailureCollateralInUseMessage(amount)
        case let .unavailable(symbol):
            strings.swapFailureCollateralInUseNoneMessage(symbol)
        }

        present(
            message: message,
            title: strings.swapFailureCollateralInUseTitle(),
            closeAction: strings.commonClose(),
            from: view
        )
    }

    func presentIntemediateAmountBelowMinimum(
        from view: ControllerBackedProtocol,
        amount: String,
        minAmount: String,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonErrorGeneralTitle()
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapIntermediateTooLowAmountToStayAbowEdMessage(
            amount,
            minAmount
        )

        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }
}
