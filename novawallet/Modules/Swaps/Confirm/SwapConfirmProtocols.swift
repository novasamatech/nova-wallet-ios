import Foundation
import BigInt
import NovaModuleSeam

protocol SwapConfirmViewProtocol: ControllerBackedProtocol {
    func didReceiveAssetIn(viewModel: SwapAssetAmountViewModel)
    func didReceiveAssetOut(viewModel: LoadableViewModelState<SwapAssetAmountViewModel>)
    func didReceiveRate(viewModel: LoadableViewModelState<String>)
    func didReceiveRoute(viewModel: LoadableViewModelState<[SwapRouteItemView.ItemViewModel]>)
    func didReceiveExecutionTime(viewModel: LoadableViewModelState<String>)
    func didReceiveSlippage(viewModel: String)
    func didReceiveNetworkFee(viewModel: LoadableViewModelState<NetworkFeeInfoViewModel>)
    func didReceiveWallet(viewModel: WalletAccountViewModel?)
    func didReceiveWarning(viewModel: String?)
    func didReceiveCommissionDisclosure(viewModel: String?)
    func didReceiveExchanger(viewModel: SwapReviewExchangerViewModel?)
    func didReceiveExchangerTerms(viewModel: SwapReviewTermsViewModel?)
    func didReceiveExchangerRefusal(message: String?)
    func didReceiveStartLoading()
    func didReceiveStopLoading()
}

@ModuleSeam
protocol SwapConfirmPresenterProtocol: AnyObject {
    func setup()
    func showRateInfo()
    func showSlippageInfo()
    func showNetworkFeeInfo()
    func showRouteDetails()
    func showAddressOptions()
    func toggleExchangerTerms()
    func showExchangerTerms()
    func confirm()
}

@ModuleSeam
protocol SwapConfirmInteractorInputProtocol: SwapBaseInteractorInputProtocol {
    func initiateSwapSubmission(of model: SwapExecutionModel)
}

@ModuleSeam
protocol SwapConfirmInteractorOutProtocol: SwapBaseInteractorOutputProtocol {
    func didCompleteSwapSubmission(with result: Result<ExtrinsicSubmittedModel, Error>)
    func didDecideMonitoredExecution(for model: SwapExecutionModel)
}

protocol SwapConfirmWireframeProtocol: SwapBaseWireframeProtocol, AddressOptionsPresentable,
    ShortTextInfoPresentable, MessageSheetPresentable, ExtrinsicSigningErrorHandling,
    ModalAlertPresenting, ExtrinsicSubmissionPresenting, WebPresentable {
    func showSwapExecution(
        from view: SwapConfirmViewProtocol?,
        model: SwapExecutionModel
    )

    func completeDelayedSubmission(
        from view: SwapConfirmViewProtocol?,
        sender: ExtrinsicSenderResolution,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        locale: Locale
    )

    func showRouteDetails(
        from view: ControllerBackedProtocol?,
        quote: AssetExchangeQuote,
        fee: AssetExchangeFee
    )

    func showFeeDetails(
        from view: ControllerBackedProtocol?,
        operations: [AssetExchangeMetaOperationProtocol],
        fee: AssetExchangeFee
    )

    func returnToForm(from view: SwapConfirmViewProtocol?)
}

extension SwapConfirmPresenterProtocolSeam: SwapConfirmPresenterProtocolForwarding {}
extension SwapConfirmInteractorInputProtocolSeam: SwapConfirmInteractorInputProtocolForwarding {}
extension SwapConfirmInteractorOutProtocolSeam: SwapConfirmInteractorOutProtocolForwarding {}
