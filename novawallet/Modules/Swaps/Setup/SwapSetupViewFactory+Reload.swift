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
        guard let wallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        let reloadedState = SwapTokensFlowState(
            assetListObservable: state.assetListObservable,
            assetExchangeParams: AssetExchangeGraphProvidingParams(wallet: wallet)
        )

        return SwapExecutionPresentedFlowHandler(
            flowState: reloadedState,
            completionClosure: swapCompletionClosure,
            originView: originView
        ).createForm(initState: initState, source: source)
    }
}
