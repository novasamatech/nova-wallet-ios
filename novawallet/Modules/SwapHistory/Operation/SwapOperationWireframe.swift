import Foundation

final class SwapOperationWireframe: SwapOperationWireframeProtocol {
    let flowState: SwapTokensFlowStateProtocol

    init(flowState: SwapTokensFlowStateProtocol) {
        self.flowState = flowState
    }

    func showRoute(from view: SwapOperationViewProtocol, context: SwapOperationContextObservable) {
        guard let route = SwapRouteDetailsViewFactory.createView(source: .history(context), state: flowState) else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: route.controller)
        view.controller.presentWithCardLayout(navigationController, animated: true)
    }

    func showSwapSetup(from view: SwapOperationViewProtocol?, state: SwapSetupInitState) {
        guard let swapView = SwapSetupViewFactory.createView(
            state: flowState,
            initState: state,
            source: .operationDetails,
            swapCompletionClosure: nil
        ) else {
            return
        }

        view?.controller.navigationController?.pushViewController(swapView.controller, animated: true)
    }
}
