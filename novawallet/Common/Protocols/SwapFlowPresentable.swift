import Foundation
import NovaAnalytics

protocol SwapFlowPresentable {
    func presentSwapFlow(
        from view: ControllerBackedProtocol?,
        state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        source: SwapSource
    )
}

extension SwapFlowPresentable {
    func presentSwapFlow(
        from view: ControllerBackedProtocol?,
        state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        source: SwapSource
    ) {
        guard let swapView = SwapSetupViewFactory.createView(
            state: state,
            initState: initState,
            source: source,
            swapCompletionClosure: nil
        ) else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: swapView.controller)

        view?.controller.presentWithCardLayout(navigationController, animated: true)
    }

    func pushSwapFlow(
        from view: ControllerBackedProtocol?,
        state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        source: SwapSource
    ) {
        guard let view, let navigationController = view.controller.navigationController else {
            presentSwapFlow(from: view, state: state, initState: initState, source: source)
            return
        }

        guard let swapView = SwapSetupViewFactory.createView(
            state: state,
            initState: initState,
            source: source,
            swapCompletionClosure: nil,
            pushedFrom: view
        ) else {
            return
        }

        navigationController.pushViewController(swapView.controller, animated: true)
    }
}
