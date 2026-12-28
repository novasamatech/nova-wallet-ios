import Foundation
import NovaModuleSeam

protocol SubtensorOperationResultDelegate: AnyObject {
    func didRequestRetry()
}

@ModuleSeam
protocol SubtensorOperationResultPresenting: SubtensorSharedStateHolding {
    func showOperationResult(
        from view: ControllerBackedProtocol?,
        request: SubtensorOperationResultRequest,
        delegate: SubtensorOperationResultDelegate
    )
}

extension SubtensorOperationResultPresenting {
    func showOperationResult(
        from view: ControllerBackedProtocol?,
        request: SubtensorOperationResultRequest,
        delegate: SubtensorOperationResultDelegate
    ) {
        guard let resultView = SubtensorOperationResultViewFactory.createView(
            for: state,
            request: request,
            delegate: delegate
        ) else {
            return
        }

        view?.controller.present(resultView.controller, animated: true)
    }
}
