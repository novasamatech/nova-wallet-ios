import Foundation

final class SwapExecutionWireframe: SwapExecutionWireframeProtocol {
    let flowState: SwapTokensFlowStateProtocol
    let flowHandler: SwapExecutionFlowHandling
    let supportURL: URL

    init(
        flowState: SwapTokensFlowStateProtocol,
        flowHandler: SwapExecutionFlowHandling,
        supportURL: URL
    ) {
        self.flowState = flowState
        self.flowHandler = flowHandler
        self.supportURL = supportURL
    }

    func showExchangerSupport(from view: ControllerBackedProtocol?) {
        guard let view else {
            return
        }

        showWeb(url: supportURL, from: view, style: .automatic)
    }

    func complete(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    ) {
        flowHandler.completeFlow(
            from: view,
            payChainAsset: payChainAsset,
            receiveChainAsset: receiveChainAsset
        )
    }

    var offersReceivedAssetDetails: Bool {
        flowHandler.offersReceivedAssetDetails
    }

    func showReceivedAssetDetails(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    ) {
        flowHandler.showReceivedAssetDetails(
            from: view,
            payChainAsset: payChainAsset,
            receiveChainAsset: receiveChainAsset
        )
    }

    func close(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        isSwapCompleted: Bool
    ) {
        flowHandler.closeFlow(
            from: view,
            payChainAsset: payChainAsset,
            receiveChainAsset: receiveChainAsset,
            isSwapCompleted: isSwapCompleted
        )
    }

    func showSwapSetup(from view: SwapExecutionViewProtocol?, initState: SwapSetupInitState) {
        flowHandler.retryFlow(from: view, initState: initState)
    }

    func showFeeDetails(
        from view: ControllerBackedProtocol?,
        operations: [AssetExchangeMetaOperationProtocol],
        fee: AssetExchangeFee
    ) {
        guard let feeView = SwapFeeDetailsViewFactory.createView(for: operations, fee: fee, state: flowState) else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: feeView.controller)
        view?.controller.presentWithCardLayout(navigationController, animated: true)
    }

    func showRouteDetails(
        from view: ControllerBackedProtocol?,
        quote: AssetExchangeQuote,
        fee: AssetExchangeFee
    ) {
        guard
            let routeDetailsView = SwapRouteDetailsViewFactory.createView(
                for: quote,
                fee: fee,
                state: flowState
            ) else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: routeDetailsView.controller)

        view?.controller.presentWithCardLayout(navigationController, animated: true)
    }
}
