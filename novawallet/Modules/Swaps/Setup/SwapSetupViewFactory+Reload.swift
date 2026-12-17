import Foundation
import NovaAnalytics

extension SwapSetupViewFactory {
    static func createView(
        reloading state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        source: SwapSource,
        swapCompletionClosure: SwapCompletionClosure?,
        pushedFrom originView: ControllerBackedProtocol?
    ) -> SwapSetupViewProtocol? {
        SwapExecutionPresentedFlowHandler(
            flowState: state,
            completionClosure: swapCompletionClosure,
            originView: originView
        ).createForm(initState: initState, source: source)
    }
}
