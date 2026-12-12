import Foundation

extension SwapSetupPresenter {
    func didReceive(exchangerRefusal: ExchangerRegionRefusal?) {
        self.exchangerRefusal = exchangerRefusal

        provideIssues()
        provideButtonState()
    }

    func provideExchangerDetailsViewModel() {
        guard let quote, quote.hasExchangeOperation else {
            view?.didReceiveExchangerDetails(viewModel: nil)
            return
        }

        let details = quote.exchangerDetails

        let viewModel = SwapExchangerDetailsViewModel(
            showsExecutionTime: details?.durationMinutes != nil,
            showsSlippage: quote.hasOnChainSwapOperation,
            warning: details?.warning
        )

        view?.didReceiveExchangerDetails(viewModel: viewModel)
    }

    func showRouteInfo() {
        guard
            quote?.hasExchangeOperation == true,
            let payChainAsset = getPayChainAsset(),
            let receiveChainAsset = getReceiveChainAsset() else {
            return
        }

        wireframe.showExchangerRouteInfo(
            from: view,
            payChainAsset: payChainAsset,
            receiveChainAsset: receiveChainAsset
        )
    }
}
