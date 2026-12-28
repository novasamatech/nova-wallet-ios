import Foundation
import BigInt
import Foundation_iOS
import NovaModuleSeam

@ModuleSeam
protocol SwapSetupViewProtocol: ControllerBackedProtocol {
    var isChartShownExpanded: Bool { get }
    var isFrontmost: Bool { get }

    func didReceiveButtonState(title: String, enabled: Bool)
    func didReceiveInputChainAsset(payViewModel viewModel: SwapAssetInputViewModel)
    func didReceiveAmount(payInputViewModel inputViewModel: AmountInputViewModelProtocol)
    func didReceiveAmountInputPrice(payViewModel: String?)
    func didReceiveTitle(payViewModel viewModel: TitleHorizontalMultiValueView.Model)
    func didReceiveInputChainAsset(receiveViewModel viewModel: SwapAssetInputViewModel)
    func didReceiveAmount(receiveInputViewModel inputViewModel: AmountInputViewModelProtocol)
    func didReceiveAmountInputPrice(receiveViewModel: SwapPriceDifferenceViewModel?)
    func didReceiveTitle(receiveViewModel viewModel: TitleHorizontalMultiValueView.Model)
    func didReceiveRate(viewModel: LoadableViewModelState<String>)
    func didReceiveRoute(viewModel: LoadableViewModelState<[SwapRouteItemView.ItemViewModel]>)
    func didReceiveExecutionTime(viewModel: LoadableViewModelState<String>)
    func didReceiveNetworkFee(viewModel: LoadableViewModelState<NetworkFeeInfoViewModel>)
    func didReceiveCommissionDisclosure(viewModel: String?)
    func didReceiveDetailsState(isAvailable: Bool)
    func didReceiveSettingsState(isAvailable: Bool)
    func didReceiveHistory(hasRunningExchange: Bool)
    func didReceive(issues: [SwapSetupViewIssue])
    func didReceive(focus: TextFieldFocus?)
    func didReceiveChart(viewModel: SwapPriceChartViewModel)
    func didReceive(quoteState: SwapSetupQuoteState)
    func didReceiveSlippage(viewModel: SwapSetupSlippageViewModel)
    func didReceiveMinReceived(viewModel: LoadableViewModelState<String>)
    func didReceiveExchangerDetails(viewModel: SwapExchangerDetailsViewModel?)
    func didStartLoading()
    func didStopLoading()
    func notifyWhenFrontmost()
}

@ModuleSeam
protocol SwapSetupPresenterProtocol: AnyObject {
    func setup()
    func didChangeVisibility(_ isVisible: Bool)
    func refreshPricesIfStale()
    func selectPayToken()
    func selectReceiveToken()
    func proceed()
    func flip(currentFocus: TextFieldFocus?)
    func updatePayAmount(_ amount: Decimal?)
    func updateReceiveAmount(_ amount: Decimal?)
    func showFeeInfo()
    func showRateInfo()
    func showSettings()
    func showHistory()
    func showRouteDetails()
    func showRouteInfo()
    func showPriceDifferenceInfo()
    func selectMaxPayAmount()
    func depositInsufficientToken()
    func selectChartExpansion(_ isExpanded: Bool)
    func didChangeChartVisibility()
    func didBecomeFrontmost()
}

protocol SwapSetupModuleInputProtocol: AnyObject {
    var currentPairInitState: SwapSetupInitState { get }
    var selectedWallet: MetaAccountModel { get }
}

protocol SwapSetupModuleInputOwnerProtocol: AnyObject {
    var swapSetupModule: SwapSetupModuleInputProtocol? { get set }
}

@ModuleSeam
protocol SwapSetupInteractorInputProtocol: SwapBaseInteractorInputProtocol {
    func refreshPricesIfStale()
    func checkAddedPayAccount(onUnsupported: @escaping () -> Void)
    func cancelPayAccountCheck()
    func update(receiveChainAsset: ChainAsset?)
    func update(payChainAsset: ChainAsset?)
    func update(feeChainAsset: ChainAsset?)
    func estimateMaxFee(for quoteArgs: AssetConversion.QuoteArgs, slippage: BigRational, feeAsset: ChainAsset)
    func cancelMaxFeeEstimate()
    func saveChartPeriod(_ period: PriceHistoryPeriod)
}

@ModuleSeam
protocol SwapSetupInteractorOutputProtocol: SwapBaseInteractorOutputProtocol {
    func didReceiveCanPayFeeInPayAsset(_ value: Bool, chainAssetId: ChainAssetId)
    func didReceiveQuoteDataChanged()
    func didChangeExchangerRoutes(available: Bool)
    func didRecoverOnChainRoutes()
    func didReceive(exchangerRefusal: ExchangerRegionRefusal?)
    func didReceive(maxFeeEstimate: AssetExchangeFee, for quoteArgs: AssetConversion.QuoteArgs)
    func didReceive(selectedCurrency: Currency)
    func didReceiveSwapHistory(hasRunningExchange: Bool)
}

@ModuleSeam
protocol SwapConfirmationPresenting: AnyObject {
    func showConfirmation(
        from view: ControllerBackedProtocol?,
        initState: SwapConfirmInitState,
        onReturn: @escaping () -> Void
    )
}

protocol SwapSetupWireframeProtocol: SwapBaseWireframeProtocol,
    ShortTextInfoPresentable,
    GetTokenOptionsPresentable,
    FeeAssetSelectionPresentable {
    func showPayTokenSelection(
        from view: ControllerBackedProtocol?,
        context: SwapTokenSelectionContext,
        completionHandler: @escaping (SwapTokenSelectionResult) -> Void
    )
    func showReceiveTokenSelection(
        from view: ControllerBackedProtocol?,
        context: SwapTokenSelectionContext,
        completionHandler: @escaping (SwapTokenSelectionResult) -> Void
    )
    func showSettings(
        from view: ControllerBackedProtocol?,
        percent: BigRational?,
        chainAsset: ChainAsset,
        completionHandler: @escaping (BigRational) -> Void
    )

    func showRouteDetails(
        from view: ControllerBackedProtocol?,
        quote: AssetExchangeQuote,
        fee: AssetExchangeFee?
    )

    func showExchangerRouteInfo(
        from view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    )

    func showFeeDetails(
        from view: ControllerBackedProtocol?,
        operations: [AssetExchangeMetaOperationProtocol],
        fee: AssetExchangeFee
    )

    func showSwapHistory(from view: ControllerBackedProtocol?)

    func popTopControllers(
        from view: ControllerBackedProtocol?,
        completion: @escaping () -> Void
    )
}

enum SwapSetupViewIssue: Equatable {
    case zeroBalance
    case insufficientBalance
    case minBalanceViolation(String)
    case noLiqudity
    case quoteUnavailable
    case zeroReceiveAmount
    case exchangerLimit(String)
    case exchangerRegionRefused

    var isExchangerLimit: Bool {
        if case .exchangerLimit = self {
            return true
        }

        return false
    }
}

extension SwapSetupViewProtocolSeam: SwapSetupViewProtocolForwarding {}
extension SwapSetupPresenterProtocolSeam: SwapSetupPresenterProtocolForwarding {}
extension SwapSetupInteractorInputProtocolSeam: SwapSetupInteractorInputProtocolForwarding {}
extension SwapSetupInteractorOutputProtocolSeam: SwapSetupInteractorOutputProtocolForwarding {}
extension SwapConfirmationPresentingSeam: SwapConfirmationPresentingForwarding {}
