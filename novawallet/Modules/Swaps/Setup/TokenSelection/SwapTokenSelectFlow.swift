import UIKit

final class SwapTokenSelectFlow {
    let state: SwapTokensFlowStateProtocol
    let formReloader: SwapFormReloading
    let visit: SwapSetupVisit

    init(
        state: SwapTokensFlowStateProtocol,
        formReloader: SwapFormReloading,
        visit: SwapSetupVisit
    ) {
        self.state = state
        self.formReloader = formReloader
        self.visit = visit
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
        let visit = visit

        guard let selectionView = SwapTokenSelectViewFactory.createView(
            state: state,
            side: side,
            context: context,
            completion: completion,
            accountAddedCompletion: { result in
                formReloader.reloadForm(
                    with: result.formInitState(side: side, context: context),
                    visit: visit
                )
            }
        ) else {
            return
        }

        view?.controller.presentWithCardLayout(selectionView.controller, animated: true)
    }
}
