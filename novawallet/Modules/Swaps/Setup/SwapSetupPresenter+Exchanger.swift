import Foundation

extension SwapSetupPresenter {
    enum ExchangerFeeState {
        case ready
        case awaitingBalance
        case insufficientBalance
    }

    // Gas estimation simulates the full ERC-20 transfer from the wallet. Only the
    // first step spends the current pay balance. Later steps receive their input en route.
    var exchangerFeeState: ExchangerFeeState {
        guard
            let quote,
            let first = quote.metaOperations.first,
            first.label == .exchange,
            first.assetIn.chain.isPureEvm,
            first.assetIn.asset.isEvmAsset else {
            return .ready
        }

        guard let payAssetBalance else {
            return .awaitingBalance
        }

        return payAssetBalance.transferable < quote.route.amountIn ? .insufficientBalance : .ready
    }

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
            showsNetworkFee: exchangerFeeState != .insufficientBalance,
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
