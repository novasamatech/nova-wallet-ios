import UIKit

final class SwapHistoryWireframe {
    let flowState: SwapTokensFlowStateProtocol

    init(flowState: SwapTokensFlowStateProtocol) {
        self.flowState = flowState
    }
}

extension SwapHistoryWireframe: SwapHistoryWireframeProtocol {
    func showFilter(
        from view: SwapHistoryViewProtocol?,
        filter: SwapHistoryFilter,
        completion: @escaping (SwapHistoryFilter) -> Void
    ) {
        guard let filterView = SwapHistoryFilterViewFactory.createView(filter: filter, completion: completion) else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: filterView.controller)

        view?.controller.presentWithCardLayout(navigationController, animated: true)
    }

    func showOperation(from view: SwapHistoryViewProtocol?, recordId: UUID) {
        guard let operationView = SwapOperationViewFactory.createView(recordId: recordId, flowState: flowState) else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: operationView.controller)

        view?.controller.presentWithCardLayout(navigationController, animated: true)
    }

    func close(view: SwapHistoryViewProtocol?) {
        view?.controller.presentingViewController?.dismiss(animated: true)
    }
}
