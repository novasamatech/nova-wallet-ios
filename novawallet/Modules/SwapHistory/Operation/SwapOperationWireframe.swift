import Foundation

final class SwapOperationWireframe: SwapOperationWireframeProtocol {
    let flowState: SwapTokensFlowStateProtocol

    init(flowState: SwapTokensFlowStateProtocol) {
        self.flowState = flowState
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
