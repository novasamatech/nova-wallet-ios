import UIKit
import NovaAnalytics

final class SwapTokenSelectFlow {
    let state: SwapTokensFlowStateProtocol
    let formReloader: SwapFormReloading
    let source: SwapSource

    init(
        state: SwapTokensFlowStateProtocol,
        formReloader: SwapFormReloading,
        source: SwapSource
    ) {
        self.state = state
        self.formReloader = formReloader
        self.source = source
    }
}

// MARK: SwapTokenSelectionFlowProtocol

extension SwapTokenSelectFlow: SwapTokenSelectionFlowProtocol {
    func showTokenSelection(
        from view: ControllerBackedProtocol?,
        side: SwapTokenSelectionSide,
        context: SwapTokenSelectionContext,
        completion: @escaping (SwapTokenSelectionResult) -> Void
    ) {
        let formReloader = formReloader
        let source = source

        guard let selectionView = SwapTokenSelectViewFactory.createView(
            state: state,
            side: side,
            context: context,
            completion: completion,
            accountAddedCompletion: { result in
                formReloader.reloadForm(
                    with: result.formInitState(side: side, context: context),
                    source: source
                )
            }
        ) else {
            return
        }

        view?.controller.presentWithCardLayout(selectionView.controller, animated: true)
    }
}
