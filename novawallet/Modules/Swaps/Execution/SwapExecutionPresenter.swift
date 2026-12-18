import Foundation
import Foundation_iOS
import NovaAnalytics

final class SwapExecutionPresenter {
    weak var view: SwapExecutionViewProtocol?
    let wireframe: SwapExecutionWireframeProtocol
    let interactor: SwapExecutionInteractorInputProtocol

    let model: SwapExecutionModel
    let executionViewModelFactory: SwapExecutionViewModelFactoryProtocol
    let detailsViewModelFactory: SwapDetailsViewModelFactoryProtocol
    let priceStore: AssetExchangePriceStoring

    var quote: AssetExchangeQuote {
        model.quote
    }

    var chainAssetIn: ChainAsset {
        model.chainAssetIn
    }

    var chainAssetOut: ChainAsset {
        model.chainAssetOut
    }

    var payAssetPrice: PriceData? {
        priceStore.fetchPrice(for: model.chainAssetIn.chainAssetId)
    }

    var receiveAssetPrice: PriceData? {
        priceStore.fetchPrice(for: model.chainAssetOut.chainAssetId)
    }

    var netAmountOut: Balance {
        quote.netReceiveEstimate
    }

    private var isCompleted: Bool {
        switch state {
        case .completed:
            true
        case let .exchanging(exchange):
            exchange.order?.state == .completed
        case .inProgress, .failed, nil:
            false
        }
    }

    private var displayedAmountIn: Balance {
        state?.settledAmountIn ?? quote.route.amountIn
    }

    private var receivedAmount: Balance? {
        switch state {
        case let .completed(_, _, amount):
            amount
        case let .exchanging(exchange):
            orderPresentation(for: exchange).receivedAmount
        default:
            nil
        }
    }

    var feeAssetPrice: PriceData? {
        priceStore.fetchPrice(for: model.feeAsset.chainAssetId)
    }

    private(set) var state: SwapExecutionState?
    private var execTimer: CountdownTimer?

    var isStatusConnectionLost = false

    private(set) var onChainCompletedAt: Date?

    var executionStartedAt: Date?

    init(
        model: SwapExecutionModel,
        interactor: SwapExecutionInteractorInputProtocol,
        wireframe: SwapExecutionWireframeProtocol,
        executionViewModelFactory: SwapExecutionViewModelFactoryProtocol,
        detailsViewModelFactory: SwapDetailsViewModelFactoryProtocol,
        priceStore: AssetExchangePriceStoring,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.model = model
        self.interactor = interactor
        self.wireframe = wireframe
        self.executionViewModelFactory = executionViewModelFactory
        self.detailsViewModelFactory = detailsViewModelFactory
        self.priceStore = priceStore
        self.localizationManager = localizationManager
    }

    deinit {
        clearTimer()
    }

    private func provideExecutionViewModel() {
        switch state {
        case let .inProgress(operationIndex):
            let titles = operationTitles
            let model = executionViewModelFactory.createInProgressViewModel(
                from: quote,
                currentOperationIndex: operationIndex,
                currentOperation: titles[operationIndex],
                remainedTime: execTimer?.remainedInterval ?? 0,
                locale: selectedLocale
            )

            view?.didReceiveExecution(viewModel: model)
            provideRunningSteps(at: operationIndex, titles: titles)
        case let .completed(date, _, receivedAmount):
            let model = executionViewModelFactory.createCompletedViewModel(
                for: date,
                receivedAmount: detailsViewModelFactory.assetViewModel(
                    chainAsset: chainAssetOut,
                    amount: receivedAmount ?? netAmountOut,
                    priceData: nil,
                    locale: selectedLocale
                ).amount,
                isEstimate: receivedAmount == nil,
                viewedAssetSymbol: wireframe.offersReceivedAssetDetails ? chainAssetOut.asset.symbol : nil,
                locale: selectedLocale
            )

            view?.didReceiveExecution(viewModel: model)
        case let .failed(failure):
            let model = executionViewModelFactory.createFailedViewModel(
                failure: failure,
                message: executionViewModelFactory.createFailureMessage(
                    for: failure,
                    heldAmount: depositAmount(at: failure.operationIndex),
                    isMixed: mixedExchangeIndex != nil,
                    quote: quote,
                    locale: selectedLocale
                ),
                locale: selectedLocale
            )

            view?.didReceiveExecution(viewModel: model)
            provideFailedSteps(for: failure)
        case let .exchanging(exchange):
            provideOrderViewModel(for: exchange)
        case nil:
            break
        }
    }

    private func provideAssetInViewModel() {
        let viewModel = detailsViewModelFactory.assetViewModel(
            chainAsset: chainAssetIn,
            amount: displayedAmountIn,
            priceData: payAssetPrice,
            locale: selectedLocale
        )

        view?.didReceiveAssetIn(viewModel: viewModel)
    }

    private func provideAssetOutViewModel() {
        let viewModel = detailsViewModelFactory.assetViewModel(
            chainAsset: chainAssetOut,
            amount: receivedAmount ?? netAmountOut,
            priceData: receiveAssetPrice,
            locale: selectedLocale
        )

        let isEstimate = (quote.hasExchangeOperation || isCompleted) && receivedAmount == nil

        view?.didReceiveAssetOut(viewModel: viewModel.approximated(isEstimate))
    }

    private func provideRateViewModel() {
        let params = RateParams(
            assetDisplayInfoIn: chainAssetIn.assetDisplayInfo,
            assetDisplayInfoOut: chainAssetOut.assetDisplayInfo,
            amountIn: displayedAmountIn,
            amountOut: receivedAmount ?? netAmountOut
        )

        let viewModel = detailsViewModelFactory.rateViewModel(from: params, locale: selectedLocale)

        view?.didReceiveRate(viewModel: .loaded(value: viewModel))
    }

    private func provideRouteViewModel() {
        let viewModel = detailsViewModelFactory.routeViewModel(from: model.quote.metaOperations)

        view?.didReceiveRoute(viewModel: .loaded(value: viewModel))
    }

    private func provideFeeViewModel() {
        let feeInFiat = model.fee.calculateTotalFeeInFiat(
            matching: model.quote.metaOperations,
            priceStore: priceStore
        )

        let viewModel = detailsViewModelFactory.feeViewModel(
            amountInFiat: feeInFiat,
            isEditable: false,
            currencyId: feeAssetPrice?.currencyId,
            locale: selectedLocale
        )

        view?.didReceiveTotalFee(viewModel: .loaded(value: viewModel))
    }

    private func updateSwapDetails() {
        provideRouteViewModel()
        provideFeeViewModel()
    }

    func updateSwapAssets() {
        provideAssetInViewModel()
        provideAssetOutViewModel()
        provideRateViewModel()
    }

    func clearTimer() {
        execTimer?.delegate = nil
        execTimer?.stop()
        execTimer = nil
    }

    func updateExchangeState(_ exchange: SwapExecutionState.Exchange) {
        state = .exchanging(exchange)
        provideOrderViewModel(for: exchange)
    }

    private func restartCountdownTimer(for reminedExecutionTime: TimeInterval) {
        let currentTimer = execTimer ?? CountdownTimer()

        currentTimer.stop()
        currentTimer.delegate = self
        currentTimer.start(with: reminedExecutionTime)

        execTimer = currentTimer
    }

    private func updateInProgressStateIfNeeded(for newOperationIndex: Int) {
        if case let .inProgress(operationIndex) = state, operationIndex == newOperationIndex {
            return
        }

        let remainedExecutionTime = model.quote.totalExecutionTime(from: newOperationIndex)

        if newOperationIndex == mixedExchangeIndex {
            onChainCompletedAt = Date()
        }

        state = .inProgress(newOperationIndex)

        restartCountdownTimer(for: remainedExecutionTime)

        provideExecutionViewModel()
    }

    private func updateCompletedStateIfNeeded(spentAmount: Balance?, receivedAmount: Balance?) {
        clearTimer()

        state = .completed(date: Date(), spentAmount: spentAmount, receivedAmount: receivedAmount)

        provideExecutionViewModel()
        updateSwapAssets()
    }

    private func updateFailedStateIfNeeded(with failure: AssetExchangeOperationFailure) {
        guard case let .inProgress(operationIndex) = state else { return }

        clearTimer()

        let model = SwapExecutionState.Failure(
            operationIndex: operationIndex,
            date: Date(),
            error: failure.error,
            txHash: failure.submittedTxHash
        )

        state = .failed(model)

        provideExecutionViewModel()
    }
}

extension SwapExecutionPresenter: CountdownTimerDelegate {
    func didStart(with _: TimeInterval) {}

    func didCountdown(remainedInterval: TimeInterval) {
        view?.didUpdateExecution(remainedTime: UInt(remainedInterval.rounded(.up)))
    }

    func didStop(with remainedInterval: TimeInterval) {
        view?.didUpdateExecution(remainedTime: UInt(remainedInterval.rounded(.up)))
    }
}

extension SwapExecutionPresenter: SwapExecutionPresenterProtocol {
    func setup() {
        provideExecutionViewModel()
        updateSwapDetails()
        updateSwapAssets()

        updateInProgressStateIfNeeded(for: 0)

        executionStartedAt = Date()

        interactor.submit(using: model.fee, networkFee: model.totalFeeInFeeAsset(priceStore: priceStore))
    }

    func showRateInfo() {
        if quote.hasExchangeOperation {
            wireframe.showExchangerRateInfo(from: view)
        } else {
            let rate = quote.commission.map { _ in AssetExchangeCommissionConstants.rate }
            wireframe.showRateInfo(from: view, commissionRate: rate)
        }
    }

    func showNetworkFeeInfo() {
        wireframe.showFeeDetails(from: view, operations: quote.metaOperations, fee: model.fee)
    }

    func showRouteDetails() {
        wireframe.showRouteDetails(
            from: view,
            quote: model.quote,
            fee: model.fee
        )
    }

    func activateDone() {
        wireframe.complete(on: view, payChainAsset: chainAssetIn, receiveChainAsset: chainAssetOut)
    }

    func activateViewReceivedAsset() {
        wireframe.showReceivedAssetDetails(
            on: view,
            payChainAsset: chainAssetIn,
            receiveChainAsset: chainAssetOut
        )
    }

    func activateClose() {
        wireframe.close(
            on: view,
            payChainAsset: chainAssetIn,
            receiveChainAsset: chainAssetOut,
            isSwapCompleted: isCompleted
        )
    }

    func activateTryAgain() {
        guard let initState = createRepeatInitState() else {
            return
        }

        wireframe.showSwapSetup(from: view, initState: initState)
    }
}

extension SwapExecutionPresenter: SwapExecutionInteractorOutputProtocol {
    func didStartExecution(for operationIndex: Int) {
        updateInProgressStateIfNeeded(for: operationIndex)
    }

    func didCompleteFullExecution(spent amountIn: Balance?, received amountOut: Balance?) {
        updateCompletedStateIfNeeded(spentAmount: amountIn, receivedAmount: amountOut)

        trackSwapCompleted()
    }

    func didFailExecution(with failure: AssetExchangeOperationFailure) {
        trackAnalytics(
            .swapFailed(reason: failure.error.analyticsSwapFailureReason, routeKind: quote.analyticsRouteKind)
        )

        updateFailedStateIfNeeded(with: failure)

        _ = wireframe.handleExtrinsicSigningErrorPresentation(
            failure.error,
            view: view,
            closeAction: .dismissAllModals,
            completionClosure: nil
        )
    }
}

extension SwapExecutionPresenter: Localizable {
    func applyLocalization() {
        if let view, view.isSetup {
            provideExecutionViewModel()
            updateSwapAssets()
            updateSwapDetails()
        }
    }
}
