import Foundation

struct EvmGasValidatedParams {
    let maximum: String
    let automatic: String
}

protocol EvmValidationErrorPresentable {
    func presentFeeToHigh(
        for view: ControllerBackedProtocol?,
        params: EvmGasValidatedParams,
        onRefresh: @escaping () -> Void,
        onProceed: @escaping () -> Void,
        locale: Locale
    )
}

extension EvmValidationErrorPresentable where Self: AlertPresentable {
    func presentFeeToHigh(
        for view: ControllerBackedProtocol?,
        params: EvmGasValidatedParams,
        onRefresh: @escaping () -> Void,
        onProceed: @escaping () -> Void,
        locale: Locale
    ) {
        let title = R.string(preferredLanguages: locale.rLanguages).localizable.evmTransactionFeeTooHighTitle()

        let message = R.string(preferredLanguages: locale.rLanguages).localizable.evmDappHighFeeMessage(
            params.maximum,
            params.automatic
        )

        let refreshAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonRefreshFee(),
            style: .normal
        ) {
            onRefresh()
        }

        let proceedAction = AlertPresentableAction(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonProceed(),
            style: .destructive
        ) {
            onProceed()
        }

        let model = AlertPresentableViewModel(
            title: title,
            message: message,
            actions: [refreshAction, proceedAction],
            closeAction: nil
        )

        present(viewModel: model, style: .alert, from: view)
    }
}
