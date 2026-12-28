import Foundation
import NovaModuleSeam

protocol SwapExecutionViewProtocol: ControllerBackedProtocol {
    func didReceiveExecution(viewModel: SwapExecutionViewModel)
    func didUpdateExecution(remainedTime: UInt)
    func didReceiveAssetIn(viewModel: SwapAssetAmountViewModel)
    func didReceiveAssetOut(viewModel: SwapAssetAmountViewModel)
    func didReceiveRate(viewModel: LoadableViewModelState<String>)
    func didReceiveRoute(viewModel: LoadableViewModelState<[SwapRouteItemView.ItemViewModel]>)
    func didReceiveTotalFee(viewModel: LoadableViewModelState<NetworkFeeInfoViewModel>)
    func didReceiveSteps(viewModel: SwapExecutionStepsViewModel)
    func didReceiveExchangeId(_ exchangeId: String?)
}

@ModuleSeam
protocol SwapExecutionPresenterProtocol: AnyObject {
    func setup()
    func showRateInfo()
    func showNetworkFeeInfo()
    func showRouteDetails()
    func activateDone()
    func activateViewReceivedAsset()
    func activateTryAgain()
    func activateClose()
    func showFailedTransaction()
    func activateContactSupport()
    func copyExchangeId()
}

@ModuleSeam
protocol SwapExecutionInteractorInputProtocol: AnyObject {
    func submit(using estimation: AssetExchangeFee, networkFee: Balance?)
}

@ModuleSeam
protocol SwapExecutionInteractorOutputProtocol: AnyObject {
    func didStartExecution(for operationIndex: Int)
    func didCompleteFullExecution(spent amountIn: Balance?, received amountOut: Balance?)
    func didFailExecution(with failure: AssetExchangeOperationFailure)
    func didHandOff(to recordId: UUID)
    func didReceive(record: SwapHistoryRecord)
    func didReceiveStatusConnection(isLost: Bool)
}

protocol SwapExecutionWireframeProtocol: ShortTextInfoPresentable, MessageSheetPresentable, AlertPresentable,
    ErrorPresentable, ExtrinsicSigningErrorHandling, OperationIdOptionsPresentable, CopyPresentable, WebPresentable {
    var offersReceivedAssetDetails: Bool { get }

    func complete(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    )

    func showReceivedAssetDetails(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    )

    func showSwapSetup(from view: SwapExecutionViewProtocol?, initState: SwapSetupInitState)

    func close(
        on view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        isSwapCompleted: Bool
    )

    func showFeeDetails(
        from view: ControllerBackedProtocol?,
        operations: [AssetExchangeMetaOperationProtocol],
        fee: AssetExchangeFee
    )

    func showRouteDetails(
        from view: ControllerBackedProtocol?,
        quote: AssetExchangeQuote,
        fee: AssetExchangeFee
    )

    func showExchangerSupport(from view: ControllerBackedProtocol?)
}

extension SwapExecutionPresenterProtocolSeam: SwapExecutionPresenterProtocolForwarding {}
extension SwapExecutionInteractorInputProtocolSeam: SwapExecutionInteractorInputProtocolForwarding {}
extension SwapExecutionInteractorOutputProtocolSeam: SwapExecutionInteractorOutputProtocolForwarding {}
