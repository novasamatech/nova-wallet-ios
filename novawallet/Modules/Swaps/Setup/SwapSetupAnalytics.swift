import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SwapSetupAnalyticsSource: AnyObject {
    var isAnotherTabSelected: Bool { get }
    var isFormFrontmost: Bool { get }
    var awaitedPayAssetId: ChainAssetId? { get }
    var quote: AssetExchangeQuote? { get }
    var quoteArgs: AssetConversion.QuoteArgs? { get }
    var quoteResult: Result<AssetExchangeQuote, Error>? { get }
    var quoteFailureAlertState: SwapQuoteFailureAlertState { get }
}

extension SwapSetupPresenter: SwapSetupAnalyticsSource {
    var isFormFrontmost: Bool { view?.isFrontmost == true }
    var awaitedPayAssetId: ChainAssetId? { maxBalanceRequote.awaitedPayAssetId }

    var isAnotherTabSelected: Bool {
        guard let tabBar = view?.controller.tabBarController else { return false }

        return tabBar.selectedIndex != MainTabBarIndex.swaps
    }
}

// Adding an account replaces the form inside the same visit.
final class SwapSetupVisit {
    fileprivate var entry: SwapSource
    fileprivate var funnel: FunnelTracker<SwapFunnel>?
    fileprivate var retriedPair: SwapSetupInitState?

    init(source: SwapSource) {
        entry = source
    }
}

final class SwapSetupAnalytics: AnalyticsTracking {
    weak var source: SwapSetupAnalyticsSource?

    private let placement: SwapSetupPlacement
    private let prices: AssetExchangePriceStoring
    private let visit: SwapSetupVisit
    private var hasLoadedQuote = false
    private var shownPairs = Set<ExchangerPair>()
    private var isRefreshing = false
    private var requestedQuote: AssetConversion.QuoteArgs?
    private var pendingFailure: SwapLoadFailureReason?

    init(
        visit: SwapSetupVisit,
        placement: SwapSetupPlacement,
        initialPair: SwapSetupInitState,
        prices: AssetExchangePriceStoring
    ) {
        self.placement = placement
        self.visit = visit
        self.prices = prices

        if placement == .swapsTab, visit.entry == .retry, visit.retriedPair == nil {
            visit.retriedPair = initialPair
        }
    }

    private func openVisit() {
        if visit.funnel == nil {
            visit.funnel = FunnelTracker(subject: .init(), stage: .setup, proceedsOn: .initiated)
            trackAnalytics(.swapScreenOpened(source: visit.entry))
        }

        trackFeatureOpened(.swap)
    }

    private func recordPresentedFailure() {
        guard let pendingFailure, source?.quoteFailureAlertState == .ended else { return }

        self.pendingFailure = nil
        trackAnalytics(.swapQuoteFailed(reason: pendingFailure))
    }
}

extension SwapSetupAnalytics: SwapSetupPresenterProtocolObserver {
    func observe(_ call: SwapSetupPresenterProtocolCall, phase: ModuleSeamPhase) {
        switch call {
        case .setup:
            if phase == .will, placement == .flow { openVisit() }
        case let .didChangeVisibility(isVisible):
            guard phase == .will else { return }

            if isVisible {
                openVisit()
                recordVisibleQuote()
            } else if placement == .swapsTab, source?.isAnotherTabSelected == true {
                visit.funnel = nil
                visit.entry = .swapsTab
            }
        case .didBecomeFrontmost:
            isRefreshing = phase == .will
            if phase == .did, visit.funnel != nil, source?.isFormFrontmost == true {
                trackFeatureOpened(.swap)
                recordVisibleQuote()
            }
        case .refreshPricesIfStale, .selectPayToken, .selectReceiveToken, .proceed, .flip, .updatePayAmount,
             .updateReceiveAmount, .showFeeInfo, .showRateInfo, .showSettings, .showHistory, .showRouteDetails,
             .showRouteInfo, .showPriceDifferenceInfo, .selectMaxPayAmount, .depositInsufficientToken,
             .selectChartExpansion, .didChangeChartVisibility:
            break
        }

        if phase == .did { recordPresentedFailure() }
    }
}

extension SwapSetupAnalytics: SwapConfirmationPresentingObserver {
    func observe(_ call: SwapConfirmationPresentingCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .showConfirmation(_, state, _) = call else { return }

        visit.funnel?.subject.source = visit.entry
        visit.funnel?.subject.quote = .init(
            pay: state.chainAssetIn, receive: state.chainAssetOut, quote: state.quote, prices: prices
        )
        visit.funnel?.record(.initiated)
    }
}

extension SwapSetupAnalytics: SwapSetupInteractorInputProtocolObserver {
    func observe(_ call: SwapSetupInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, visit.entry == .retry, let retriedPair = visit.retriedPair else { return }

        switch call {
        case let .updatePayChainAsset(asset):
            if asset?.chainAssetId != retriedPair.payChainAsset?.chainAssetId { visit.entry = .swapsTab }
        case let .updateReceiveChainAsset(asset):
            if asset?.chainAssetId != retriedPair.receiveChainAsset?.chainAssetId { visit.entry = .swapsTab }
        case .updateFeeChainAsset, .refreshPricesIfStale, .checkAddedPayAccount, .cancelPayAccountCheck,
             .estimateMaxFee, .cancelMaxFeeEstimate, .saveChartPeriod:
            break
        }
    }
}

extension SwapSetupAnalytics: SwapSetupInteractorOutputProtocolObserver {
    func observe(_ call: SwapSetupInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        switch call {
        case .didReceiveQuoteDataChanged, .didChangeExchangerRoutes, .didRecoverOnChainRoutes:
            isRefreshing = phase == .will
        case .didReceiveCanPayFeeInPayAsset, .didReceiveExchangerRefusal, .didReceiveMaxFeeEstimate,
             .didReceiveSelectedCurrency, .didReceiveSwapHistory:
            break
        }
    }
}

extension SwapSetupAnalytics: SwapBaseInteractorInputProtocolObserver {
    func observe(_ call: SwapBaseInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .calculateQuote(args, _) = call else { return }

        // A pool refresh can replace an in-flight request with identical arguments.
        requestedQuote = !isRefreshing && source?.quoteResult == nil ? args : nil
        pendingFailure = nil
    }
}

extension SwapSetupAnalytics: SwapBaseInteractorOutputProtocolObserver {
    func observe(_ call: SwapBaseInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        switch call {
        case let .didReceiveBalance(balance, assetId):
            // Only the first balance awaited by a Max tap continues the user's request.
            isRefreshing = phase == .will && (balance == nil || source?.awaitedPayAssetId != assetId)
        case .didReceiveCollateralLimit, .didReceiveBaseError(.collateralLimit):
            isRefreshing = phase == .will
        case let .didReceiveBaseError(.quote(error, args)):
            // A no-route response can synchronously start a deferred recovery.
            isRefreshing = phase == .will
            if phase == .did { recordFailure(error, for: args) }
        default:
            break
        }
    }

    private func recordFailure(_ error: Error, for args: AssetConversion.QuoteArgs) {
        guard
            requestedQuote == args, source?.quoteArgs == args,
            SwapQuoteFailure(error: error) == .fetchFailed else {
            return
        }

        requestedQuote = nil
        pendingFailure = error.analyticsSwapLoadFailureReason
        recordPresentedFailure()
    }
}

extension SwapSetupAnalytics: SwapSetupViewProtocolObserver {
    func observe(_ call: SwapSetupViewProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did, case let .didReceiveQuoteState(state) = call else { return }

        hasLoadedQuote = state == .loaded
        recordVisibleQuote()
    }

    private func recordVisibleQuote() {
        guard
            visit.funnel != nil, hasLoadedQuote, source?.isFormFrontmost == true,
            let quote = source?.quote, quote.hasExchangeOperation,
            let pay = quote.metaOperations.first?.assetIn,
            let receive = quote.metaOperations.last?.assetOut,
            let input = AnalyticsChainAssetContent(chainAsset: pay),
            let output = AnalyticsChainAssetContent(chainAsset: receive),
            shownPairs.insert(ExchangerPair(pay: pay.chainAssetId, receive: receive.chainAssetId)).inserted else {
            return
        }

        trackAnalytics(.swapExchangerQuoteShown(
            assetIn: input.asset, assetOut: output.asset,
            networkIn: input.network, networkOut: output.network,
            routeKind: quote.analyticsRouteKind
        ))
    }
}

extension SwapSetupAnalytics: AssetPriceChartModuleOutputProtocolObserver {
    func observe(_ call: AssetPriceChartModuleOutputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did, case .didReceiveChartState = call else { return }

        recordPresentedFailure()
    }
}
