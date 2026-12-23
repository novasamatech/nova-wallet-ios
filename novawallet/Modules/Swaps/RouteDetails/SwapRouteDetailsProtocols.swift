protocol SwapRouteDetailsViewProtocol: ControllerBackedProtocol {
    func didReceive(viewModel: SwapRouteDetailsViewModel)
    func didReceiveExchangerDetails(isExchange: Bool, isEstimate: Bool)
}

protocol SwapRouteDetailsPresenterProtocol: AnyObject {
    func setup()
    func openExchangerTerms()
}

protocol SwapRouteDetailsWireframeProtocol: WebPresentable {}
