import Foundation

protocol BaseErrorPresentable {
    func presentAmountTooHigh(from view: ControllerBackedProtocol, locale: Locale?)
    func presentFeeNotReceived(from view: ControllerBackedProtocol, locale: Locale?)
    func presentFeeTooHigh(
        from view: ControllerBackedProtocol,
        balance: String,
        fee: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    )
    func presentExtrinsicFailed(from view: ControllerBackedProtocol, locale: Locale?)
    func presentInvalidAddress(from view: ControllerBackedProtocol, chainName: String, locale: Locale?)
    func presentUpToForFee(
        from view: ControllerBackedProtocol,
        available: String,
        fee: String,
        maxClosure: @escaping () -> Void,
        locale: Locale?
    )

    func presentUpToForFee(
        from view: ControllerBackedProtocol,
        available: String,
        fee: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    )

    func presentExistentialDepositWarning(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )

    func presentIsSystemAccount(
        from view: ControllerBackedProtocol?,
        onContinue: @escaping () -> Void,
        locale: Locale?
    )

    // swiftlint:disable:next function_parameter_count
    func presentMinBalanceViolated(
        from view: ControllerBackedProtocol,
        minBalanceForOperation: String,
        currentBalance: String,
        needToAddBalance: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    )

    func presentNoProfitAfterClaimRewards(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )
}

extension BaseErrorPresentable where Self: AlertPresentable & ErrorPresentable {
    func presentAmountTooHigh(from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonNotEnoughBalanceMessage()
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonErrorGeneralTitle()
        let closeAction = R.string(preferredLanguages: locale.rLanguages).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentFeeNotReceived(from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.feeNotYetLoadedMessage()
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.feeNotYetLoadedTitle()
        let closeAction = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentExtrinsicFailed(from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonTransactionFailed()
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonErrorGeneralTitle()
        let closeAction = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentFeeTooHigh(
        from view: ControllerBackedProtocol,
        balance: String,
        fee: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    ) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonNotEnoughFeeMessage_v380(
            fee,
            balance
        )

        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonNotEnoughFeeTitle()

        presentFeeAlert(title: title, message: message, getToken: getToken, from: view, locale: locale)
    }

    func presentUpToForFee(
        from view: ControllerBackedProtocol,
        available: String,
        fee: String,
        maxClosure: @escaping () -> Void,
        locale: Locale?
    ) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonUseMaxDueFeeMessage(
            available,
            fee
        )

        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonInsufficientBalance()

        let cancelTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonCancel()

        let maxTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swipeGovAmountAlertUseMax()

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [
                .init(title: cancelTitle),
                .init(title: maxTitle, handler: maxClosure)
            ],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    func presentUpToForFee(
        from view: ControllerBackedProtocol,
        available: String,
        fee: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    ) {
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonUseMaxDueFeeMessage(
            available,
            fee
        )

        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonInsufficientBalance()

        presentFeeAlert(title: title, message: message, getToken: getToken, from: view, locale: locale)
    }

    func presentExistentialDepositWarning(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonExistentialWarningTitle()
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonExistentialWarningMessage_v2_2_0()

        presentWarning(
            for: title,
            message: message,
            action: action,
            view: view,
            locale: locale
        )
    }

    func presentWarning(
        for title: String,
        message: String,
        action: @escaping () -> Void,
        view: ControllerBackedProtocol,
        locale: Locale?
    ) {
        let proceedTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonProceed()
        let proceedAction = AlertPresentableAction(title: proceedTitle) {
            action()
        }

        let closeTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonCancel()

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [proceedAction],
            closeAction: closeTitle
        )

        present(
            viewModel: viewModel,
            style: .alert,
            from: view
        )
    }

    func presentInvalidAddress(from view: ControllerBackedProtocol, chainName: String, locale: Locale?) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonValidationInvalidAddressTitle()

        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonInvalidAddressFormat(chainName)

        let closeAction = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonClose()

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentIsSystemAccount(
        from view: ControllerBackedProtocol?,
        onContinue: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.sendSystemAccountTitle()
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.sendSystemAccountMessage()

        let continueAction = AlertPresentableAction(
            title: R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.commonContinue(),
            style: .destructive
        ) {
            onContinue()
        }

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [continueAction],
            closeAction: R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.commonCancel()
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }

    // swiftlint:disable:next function_parameter_count
    func presentMinBalanceViolated(
        from view: ControllerBackedProtocol,
        minBalanceForOperation: String,
        currentBalance: String,
        needToAddBalance: String,
        getToken: FeeTokenOffer?,
        locale: Locale?
    ) {
        let title = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.amountTooLow()
        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.transactionMinBalanceViolationMessage(
            minBalanceForOperation,
            currentBalance,
            needToAddBalance
        )

        presentFeeAlert(title: title, message: message, getToken: getToken, from: view, locale: locale)
    }

    func presentNoProfitAfterClaimRewards(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonConfirmationTitle()
        let message = R.string(preferredLanguages: locale.rLanguages).localizable.stakingWarningTinyPayout()

        presentWarning(
            for: title,
            message: message,
            action: action,
            view: view,
            locale: locale
        )
    }
}

private extension BaseErrorPresentable where Self: AlertPresentable & ErrorPresentable {
    func presentFeeAlert(
        title: String,
        message: String,
        getToken: FeeTokenOffer?,
        from view: ControllerBackedProtocol,
        locale: Locale?
    ) {
        let closeTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonClose()

        guard let getToken else {
            present(message: message, title: title, closeAction: closeTitle, from: view)
            return
        }

        let getTitle = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapsSetupDepositButtonTitle(getToken.symbol)

        let viewModel = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [
                .init(title: closeTitle),
                .init(title: getTitle, handler: getToken.handler)
            ],
            closeAction: nil
        )

        present(viewModel: viewModel, style: .alert, from: view)
    }
}
