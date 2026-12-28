import Foundation

class OnChainTransferSetupWireframe: OnChainTransferSetupWireframeProtocol {
    let transferCompletion: TransferCompletionClosure?
    let analyticsFlow: TransferAnalyticsFlow

    init(
        transferCompletion: TransferCompletionClosure?,
        analyticsFlow: TransferAnalyticsFlow
    ) {
        self.transferCompletion = transferCompletion
        self.analyticsFlow = analyticsFlow
    }

    func showConfirmation(
        from view: TransferSetupChildViewProtocol?,
        request: OnChainTransferConfirmation
    ) {
        guard let confirmView = TransferConfirmOnChainViewFactory.createView(
            request: request,
            transferCompletion: transferCompletion,
            analyticsFlow: analyticsFlow
        ) else {
            return
        }

        guard let navigationController = view?.controller.navigationController else {
            return
        }
        confirmView.controller.hidesBottomBarWhenPushed = true
        navigationController.pushViewController(confirmView.controller, animated: true)
    }
}

final class EvmOnChainTransferSetupWireframe: OnChainTransferSetupWireframe, EvmValidationErrorPresentable {}
