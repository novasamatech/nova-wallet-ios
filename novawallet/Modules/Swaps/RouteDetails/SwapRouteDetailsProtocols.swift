protocol SwapRouteDetailsViewProtocol: ControllerBackedProtocol {
    func didReceive(viewModel: SwapRouteDetailsViewModel)
    func didReceiveExchangerNote(isVisible: Bool)
}

protocol SwapRouteDetailsPresenterProtocol: AnyObject {
    func setup()
    func openExchangerTerms()
}

protocol SwapRouteDetailsWireframeProtocol: WebPresentable {}
