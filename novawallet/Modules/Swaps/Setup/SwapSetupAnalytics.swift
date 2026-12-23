import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SwapSetupAnalyticsSource: AnyObject {
    var isAnotherTabSelected: Bool { get }
    var quote: AssetExchangeQuote? { get }
    var quoteArgs: AssetConversion.QuoteArgs? { get }
    var quoteResult: Result<AssetExchangeQuote, Error>? { get }
    var quoteFailureAlertState: SwapQuoteFailureAlertState { get }
}

extension SwapSetupPresenter: SwapSetupAnalyticsSource {
    var isAnotherTabSelected: Bool {
        guard let tabBar = view?.controller.tabBarController else { return false }

        return tabBar.selectedIndex != MainTabBarIndex.swaps
    }
}

final class SwapSetupAnalytics: AnalyticsTracking {
    weak var source: SwapSetupAnalyticsSource?

    private let placement: SwapSetupPlacement
    private let prices: AssetExchangePriceStoring
    private let retriedPair: SwapSetupInitState?
    private var entry: SwapSource
    private var funnel: FunnelTracker<SwapFunnel>?
    private var shownPairs = Set<ExchangerPair>()
    private var isRefreshing = false
    private var requestedQuote: AssetConversion.QuoteArgs?
    private var pendingFailure: SwapLoadFailureReason?

    init(
        entry: SwapSource,
        placement: SwapSetupPlacement,
        initialPair: SwapSetupInitState,
        prices: AssetExchangePriceStoring
    ) {
        self.placement = placement
        self.entry = entry
        self.prices = prices
        retriedPair = placement == .swapsTab && entry == .retry ? initialPair : nil
    }

    private func openVisit() {
        if funnel == nil {
            funnel = FunnelTracker(subject: .init(), stage: .setup, proceedsOn: .initiated)
            trackAnalytics(.swapScreenOpened(source: entry))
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
            guard phase == .will, placement == .swapsTab else { return }

            if isVisible {
                openVisit()
            } else if source?.isAnotherTabSelected == true {
                funnel = nil
                entry = .swapsTab
            }
        case .didBecomeFrontmost:
            isRefreshing = phase == .will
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

        funnel?.subject.source = entry
        funnel?.subject.quote = .init(
            pay: state.chainAssetIn, receive: state.chainAssetOut, quote: state.quote, prices: prices
        )
        funnel?.record(.initiated)
    }
}

extension SwapSetupAnalytics: SwapSetupInteractorInputProtocolObserver {
    func observe(_ call: SwapSetupInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, entry == .retry, let retriedPair else { return }

        switch call {
        case let .updatePayChainAsset(asset):
            if asset?.chainAssetId != retriedPair.payChainAsset?.chainAssetId { entry = .swapsTab }
        case let .updateReceiveChainAsset(asset):
            if asset?.chainAssetId != retriedPair.receiveChainAsset?.chainAssetId { entry = .swapsTab }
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
        guard
            phase == .did, case let .didReceiveBaseError(.quote(error, args)) = call,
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
        guard
            phase == .did, case .didReceiveQuoteState(.loaded) = call,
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
