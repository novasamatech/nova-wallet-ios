import Foundation

extension SwapSetupPresenter {
    func proceed() {
        runValidation(
            interactor: interactor,
            locale: selectedLocale,
            notifyingOnSuccess: { [weak self] swapModel in
                self?.view?.didStopLoading()

                guard let quote = self?.quote else {
                    return
                }

                let confirmInitState = SwapConfirmInitState(
                    chainAssetIn: swapModel.payChainAsset,
                    chainAssetOut: swapModel.receiveChainAsset,
                    feeChainAsset: swapModel.feeChainAsset,
                    slippage: swapModel.slippage,
                    quote: quote,
                    quoteArgs: swapModel.quoteArgs,
                    payAssetCollateralLimit: swapModel.payAssetCollateralLimit,
                    maxAmountFeeModel: self?.quotedMaxAmountFee
                )

                self?.trackProceededToConfirmation(for: swapModel, quote: quote)

                self?.wireframe.showConfirmation(
                    from: self?.view,
                    initState: confirmInitState,
                    onReturn: { [weak self] in
                        self?.hasPendingPoolRequote = true
                        self?.view?.notifyWhenFrontmost()
                    }
                )
            },
            notifyingOnStop: { [weak self] _ in
                self?.view?.didStopLoading()
            }, notifyingOnResume: { [weak self] _ in
                self?.view?.didStartLoading()
            }
        )
    }
}
