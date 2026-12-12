import Foundation
import BigInt
import Foundation_iOS
import NovaAnalytics

final class SwapConfirmPresenter: SwapBasePresenter {
    weak var view: SwapConfirmViewProtocol?
    let wireframe: SwapConfirmWireframeProtocol
    let interactor: SwapConfirmInteractorInputProtocol
    let initState: SwapConfirmInitState
    let slippageBounds: SlippageBounds
    let exchangerDependencies: SwapConfirmExchangerDependencies

    var accountId: AccountId? {
        selectedWallet.fetch(for: initState.chainAssetOut.chain.accountRequest())?.accountId
    }

    let viewModelFactory: SwapDetailsViewModelFactoryProtocol

    var quoteArgs: AssetConversion.QuoteArgs

    private var poolLimitCorrectionCounter = MaxCounter.feeCorrection()

    private var waitsForCollateralLimit = false

    private let abandonTracker = AnalyticsAbandonTracker {
        AnalyticsEvent.swapAbandoned(stage: .confirm)
    }

    var confirmedAt: Date?
    var exchangerState = SwapConfirmExchangerState()

    init(
        interactor: SwapConfirmInteractorInputProtocol,
        wireframe: SwapConfirmWireframeProtocol,
        initState: SwapConfirmInitState,
        selectedWallet: MetaAccountModel,
        viewModelFactory: SwapDetailsViewModelFactoryProtocol,
        priceDifferenceFactory: SwapPriceDifferenceModelFactoryProtocol,
        priceStore: AssetExchangePriceStoring,
        slippageBounds: SlippageBounds,
        exchangerDependencies: SwapConfirmExchangerDependencies,
        dataValidatingFactory: SwapDataValidatorFactoryProtocol,
        localizationManager: LocalizationManagerProtocol,
        logger: LoggerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.slippageBounds = slippageBounds
        self.exchangerDependencies = exchangerDependencies
        self.initState = initState
        quoteArgs = initState.quoteArgs

        super.init(
            selectedWallet: selectedWallet,
            dataValidatingFactory: dataValidatingFactory,
            priceDiffFactory: priceDifferenceFactory,
            priceStore: priceStore,
            logger: logger
        )

        quoteResult = .success(initState.quote)
        collateralLimits[initState.chainAssetIn.chainAssetId] = initState.payAssetCollateralLimit
        maxAmountFeeModel = initState.maxAmountFeeModel
        self.localizationManager = localizationManager
    }

    override func getSpendingInputAmount() -> Decimal? {
        quote?.route.amountIn.decimal(precision: initState.chainAssetIn.asset.precision)
    }

    override func getQuoteArgs() -> AssetConversion.QuoteArgs? {
        quoteArgs
    }

    override func getSlippage() -> BigRational {
        initState.slippage
    }

    override func getPayChainAsset() -> ChainAsset? {
        initState.chainAssetIn
    }

    override func getReceiveChainAsset() -> ChainAsset? {
        initState.chainAssetOut
    }

    override func getFeeChainAsset() -> ChainAsset? {
        initState.feeChainAsset
    }

    override func shouldHandleRoute(for _: AssetConversion.QuoteArgs?) -> Bool {
        quoteArgs == quoteArgs
    }

    override func estimateFee() {
        guard let quote else {
            return
        }

        fee = nil
        provideFeeViewModel()

        interactor.calculateFee(
            for: quote.route,
            slippage: initState.slippage,
            feeAsset: initState.feeChainAsset
        )
    }

    override func applySwapMax() {
        let maxAmount = getMaxModel().calculate()

        guard
            maxAmount > 0,
            let maxAmountInPlank = maxAmount.toSubstrateAmount(
                precision: initState.chainAssetIn.assetDisplayInfo.assetPrecision
            ) else {
            return
        }

        maxAmountFeeModel = fee

        quoteArgs = AssetConversion.QuoteArgs(
            assetIn: initState.quoteArgs.assetIn,
            assetOut: initState.quoteArgs.assetOut,
            amount: maxAmountInPlank,
            direction: .sell
        )

        view?.didReceiveStartLoading()

        interactor.calculateQuote(for: quoteArgs, scope: .requoting(quote ?? initState.quote))
    }

    override func canApplyPoolTradeLimit() -> Bool {
        poolLimitCorrectionCounter.hasBudget()
    }

    override func handleFailedAsyncValidation() {
        guard quote?.hasExchangeOperation == true else {
            return
        }

        view?.didReceiveStopLoading()
    }

    override func resetPoolTradeLimitCorrection() {
        poolLimitCorrectionCounter.resetCounter()
    }

    override func applyPoolTradeLimit(amount: Balance, direction: AssetConversion.Direction) {
        guard poolLimitCorrectionCounter.incrementCounterIfPossible() else {
            return
        }

        maxAmountFeeModel = nil

        quoteArgs = AssetConversion.QuoteArgs(
            assetIn: initState.quoteArgs.assetIn,
            assetOut: initState.quoteArgs.assetOut,
            amount: amount,
            direction: direction
        )

        view?.didReceiveStartLoading()

        interactor.calculateQuote(for: quoteArgs, scope: .requoting(quote ?? initState.quote))
    }

    override func handleBaseError(_ error: SwapBaseError) {
        handleBaseError(
            error,
            view: view,
            interactor: interactor,
            wireframe: wireframe,
            locale: selectedLocale
        )

        if case .quote = error, quote?.hasExchangeOperation != true {
            view?.didReceiveStopLoading()
        }
    }

    override func handleNewQuote(_ quote: AssetExchangeQuote, for _: AssetConversion.QuoteArgs) {
        quoteResult = .success(quote)
        fee = nil

        view?.didReceiveStopLoading()

        updateViews()
        estimateFee()
    }

    override func handleNewFee(
        _: AssetExchangeFee?,
        feeChainAssetId _: ChainAssetId?
    ) {
        provideRouteViewModel()
        provideFeeViewModel()
        provideAssetOutViewModel()
        provideRateViewModel()
    }

    override func handleNewPrice(_: PriceData?, priceId: AssetModel.PriceId) {
        if initState.chainAssetIn.asset.priceId == priceId {
            provideAssetInViewModel()
        }

        if initState.chainAssetOut.asset.priceId == priceId {
            provideAssetOutViewModel()
        }

        if initState.feeChainAsset.asset.priceId == priceId {
            provideFeeViewModel()
        }
    }

    override func handleNewCollateralLimit(for _: ChainAssetId) {
        guard waitsForCollateralLimit else {
            return
        }

        waitsForCollateralLimit = false
        view?.didReceiveStopLoading()
    }

    override func canAdoptRequote(_ result: Result<AssetExchangeQuote, Error>) -> Bool {
        adoptsReviewRequote(result)
    }

    override func getExchangerConfirmValidations(for _: SwapModel, locale _: Locale) -> [DataValidating] {
        [canSignExchangerDeposit()]
    }

    override func handleExchangerRouteChange(
        _ result: Result<AssetExchangeQuote, Error>,
        for _: AssetConversion.QuoteArgs
    ) {
        guard case let .failure(error as ExchangerQuoteError) = result else {
            returnToForm()
            return
        }

        guard error != .regionRefused else {
            applyExchangerRegionRefusal()
            return
        }

        view?.didReceiveStopLoading()

        presentExchangerStop(error) { [weak self] in
            self?.confirm()
        }
    }
}

extension SwapConfirmPresenter {
    private func provideAssetInViewModel() {
        guard let quote else {
            return
        }

        let viewModel = viewModelFactory.assetViewModel(
            chainAsset: initState.chainAssetIn,
            amount: quote.route.amountIn,
            priceData: payAssetPriceData,
            locale: selectedLocale
        )

        view?.didReceiveAssetIn(viewModel: viewModel)
    }

    private func provideAssetOutViewModel() {
        guard quote != nil else {
            view?.didReceiveAssetOut(viewModel: .loading)
            return
        }

        let viewModel = viewModelFactory.assetViewModel(
            chainAsset: initState.chainAssetOut,
            amount: netAmountOut,
            priceData: receiveAssetPriceData,
            locale: selectedLocale
        )

        view?.didReceiveAssetOut(viewModel: .loaded(value: estimatingExchangerAmount(viewModel)))
    }

    func reviewRateViewModel(for quote: AssetExchangeQuote, locale: Locale) -> String {
        let params = RateParams(
            assetDisplayInfoIn: initState.chainAssetIn.assetDisplayInfo,
            assetDisplayInfoOut: initState.chainAssetOut.assetDisplayInfo,
            amountIn: quote.route.amountIn,
            amountOut: quote.netReceiveEstimate
        )

        return viewModelFactory.rateViewModel(from: params, locale: locale)
    }

    private func provideRateViewModel() {
        guard let quote else {
            view?.didReceiveRate(viewModel: .loading)
            return
        }

        let viewModel = reviewRateViewModel(for: quote, locale: selectedLocale)

        view?.didReceiveRate(viewModel: .loaded(value: viewModel))
    }

    private func provideRouteViewModel() {
        guard let quote, fee != nil else {
            view?.didReceiveRoute(viewModel: .loading)
            return
        }

        let viewModel = viewModelFactory.routeViewModel(from: quote.metaOperations)

        view?.didReceiveRoute(viewModel: .loaded(value: viewModel))
    }

    private func provideExecutionTimeViewModel() {
        guard let quote else {
            view?.didReceiveExecutionTime(viewModel: .loading)
            return
        }

        let viewModel = if let duration = quote.exchangerDetails?.durationMinutes {
            viewModelFactory.exchangerExecutionTimeViewModel(from: duration, locale: selectedLocale)
        } else {
            viewModelFactory.executionTimeViewModel(from: quote.totalExecutionTime(), locale: selectedLocale)
        }

        view?.didReceiveExecutionTime(viewModel: .loaded(value: viewModel))
    }

    private func provideSlippageViewModel() {
        let viewModel = viewModelFactory.slippageViewModel(slippage: initState.slippage, locale: selectedLocale)
        view?.didReceiveSlippage(viewModel: viewModel)
        let enforcesSlippage = quote.map { !$0.hasExchangeOperation || $0.hasOnChainSwapOperation } ?? true
        let warning = enforcesSlippage
            ? slippageBounds.warning(for: initState.slippage.decimalValue, locale: selectedLocale)
            : nil
        view?.didReceiveWarning(viewModel: warning)
    }

    private func provideFeeViewModel() {
        guard
            let operations = quote?.metaOperations,
            let fee = fee?.calculateTotalFeeInFiat(matching: operations, priceStore: priceStore) else {
            view?.didReceiveNetworkFee(viewModel: .loading)
            return
        }

        let viewModel = viewModelFactory.feeViewModel(
            amountInFiat: fee,
            isEditable: false,
            currencyId: feeAssetPriceData?.currencyId,
            locale: selectedLocale
        )

        view?.didReceiveNetworkFee(viewModel: .loaded(value: viewModel))
    }

    private func provideWalletViewModel() {
        guard quote?.hasExchangeOperation != true else {
            view?.didReceiveWallet(viewModel: nil)
            return
        }

        guard let chainAccountResponse = selectedWallet.fetchMetaChainAccount(
            for: initState.chainAssetOut.chain.accountRequest()
        ) else {
            return
        }

        let viewModel = viewModelFactory.walletViewModel(metaAccountResponse: chainAccountResponse)

        view?.didReceiveWallet(viewModel: viewModel)
    }

    private func updateViews() {
        provideAssetInViewModel()
        provideAssetOutViewModel()
        provideRateViewModel()
        provideRouteViewModel()
        provideExecutionTimeViewModel()
        provideSlippageViewModel()
        provideFeeViewModel()
        provideWalletViewModel()
        provideCommissionDisclosureViewModel()
        provideExchangerViewModels()
    }

    private func submit(fee: AssetExchangeFee, quote: AssetExchangeQuote) {
        let executionModel = SwapExecutionModel(
            chainAssetIn: initState.chainAssetIn,
            chainAssetOut: initState.chainAssetOut,
            feeAsset: initState.feeChainAsset,
            quote: quote,
            fee: fee
        )

        view?.didReceiveStartLoading()

        interactor.initiateSwapSubmission(of: executionModel)
    }

    private func handleValidatedConfirmation() {
        guard let fee, let quote else {
            view?.didReceiveStopLoading()
            return
        }

        guard claimExchangerSubmission(for: quote) else {
            return
        }

        abandonTracker.markProceeded()

        trackSwapConfirmed()

        submit(fee: fee, quote: quote)
    }
}

extension SwapConfirmPresenter: SwapConfirmPresenterProtocol {
    func setup() {
        waitsForCollateralLimit = isPayAssetCollateralLimitPending
        exchangerState.showsTerms = initState.quote.hasExchangeOperation
            && !exchangerDependencies.settingsManager.exchangerTermsAccepted

        interactor.setup()
        estimateFee()
        updateViews()

        if waitsForCollateralLimit {
            view?.didReceiveStartLoading()
        }
    }

    func showRateInfo() {
        guard quote?.hasExchangeOperation != true else {
            wireframe.showExchangerRateInfo(from: view)
            return
        }

        wireframe.showRateInfo(
            from: view,
            commissionRate: chargesCommission ? AssetExchangeCommissionConstants.rate : nil
        )
    }

    func showSlippageInfo() {
        wireframe.showSlippageInfo(from: view)
    }

    func showNetworkFeeInfo() {
        guard let fee, let quote else {
            return
        }

        wireframe.showFeeDetails(
            from: view,
            operations: quote.metaOperations,
            fee: fee
        )
    }

    func showAddressOptions() {
        guard let view = view else {
            return
        }

        guard let address = try? accountId?.toAddress(using: initState.chainAssetOut.chain.chainFormat) else {
            return
        }

        wireframe.presentAccountOptions(
            from: view,
            address: address,
            chain: initState.chainAssetIn.chain,
            locale: selectedLocale
        )
    }

    func showRouteDetails() {
        guard let fee, let quote else {
            return
        }

        wireframe.showRouteDetails(
            from: view,
            quote: quote,
            fee: fee
        )
    }

    func confirm() {
        guard let swapModel = getSwapModel(), !exchangerState.hasSubmitted, !exchangerState.isRegionRefused else {
            return
        }

        confirmedAt = Date()

        let validators = getBaseValidations(
            for: swapModel,
            interactor: interactor,
            locale: selectedLocale
        )

        DataValidationRunner(validators: validators).runValidation(
            notifyingOnSuccess: { [weak self] in
                self?.handleValidatedConfirmation()
            },
            notifyingOnStop: { [weak self] problem in
                self?.handleConfirmationStop(problem)
            },
            notifyingOnResume: { [weak self] _ in
                self?.view?.didReceiveStartLoading()
            }
        )
    }
}

extension SwapConfirmPresenter: SwapConfirmInteractorOutProtocol {
    func didCompleteSwapSubmission(with result: Result<ExtrinsicSubmittedModel, Error>) {
        switch result {
        case let .success(model):
            trackSwapCompleted()

            wireframe.completeDelayedSubmission(
                from: view,
                sender: model.sender,
                payChainAsset: initState.chainAssetIn,
                receiveChainAsset: initState.chainAssetOut,
                locale: selectedLocale
            )
        case let .failure(error):
            exchangerState.clearSubmission()
            view?.didReceiveStopLoading()

            logger.error("Swap failed: \(error)")

            trackAnalytics(
                .swapFailed(
                    reason: error.analyticsSwapFailureReason,
                    routeKind: (quote ?? initState.quote).analyticsRouteKind
                )
            )

            _ = wireframe.handleExtrinsicSigningErrorPresentation(
                error,
                view: view,
                closeAction: .dismissAllModals,
                completionClosure: nil
            )
        }
    }

    func didDecideMonitoredExecution(for model: SwapExecutionModel) {
        wireframe.showSwapExecution(from: view, model: model)
    }
}

extension SwapConfirmPresenter: Localizable {
    func applyLocalization() {
        if view?.isSetup == true {
            updateViews()
        }
    }
}
