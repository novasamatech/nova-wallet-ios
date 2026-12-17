import Foundation
import NovaAnalytics

extension SwapSetupPresenter: AnalyticsTracking {
    func trackScreenOpened() {
        trackAnalytics(.swapScreenOpened(source: source))
        trackFeatureOpened(.swap)
    }

    func endRetryAttemptIfPairChanged() {
        guard placement == .swapsTab, source == .retry else {
            return
        }

        let isRetriedPair = getPayChainAsset()?.chainAssetId == initState.payChainAsset?.chainAssetId &&
            getReceiveChainAsset()?.chainAssetId == initState.receiveChainAsset?.chainAssetId

        if !isRetriedPair {
            source = .swapsTab
        }
    }

    func trackProceededToConfirmation(for swapModel: SwapModel, quote: AssetExchangeQuote) {
        abandonTracker.markProceeded()

        guard
            let payContent = AnalyticsChainAssetContent(chainAsset: swapModel.payChainAsset),
            let receiveContent = AnalyticsChainAssetContent(chainAsset: swapModel.receiveChainAsset) else {
            return
        }

        let amountIn = quote.route.amountIn.decimal(precision: swapModel.payChainAsset.asset.precision)

        trackAnalytics(
            AnalyticsEvent.swapInitiated(
                source: source,
                assetIn: payContent.asset,
                assetOut: receiveContent.asset,
                networkIn: payContent.network,
                networkOut: receiveContent.network,
                amount: amountIn,
                price: payAssetPriceData?.analyticsRate,
                routeKind: quote.analyticsRouteKind
            )
        )
    }

    func trackExchangerQuoteShownIfNeeded() {
        guard
            let quote,
            quote.hasExchangeOperation,
            let payChainAsset = quote.metaOperations.first?.assetIn,
            let receiveChainAsset = quote.metaOperations.last?.assetOut,
            let payContent = AnalyticsChainAssetContent(chainAsset: payChainAsset),
            let receiveContent = AnalyticsChainAssetContent(chainAsset: receiveChainAsset) else {
            return
        }

        let pair = ExchangerPair(pay: payChainAsset.chainAssetId, receive: receiveChainAsset.chainAssetId)

        guard exchangerQuoteShownPairs.insert(pair).inserted else {
            return
        }

        trackAnalytics(
            AnalyticsEvent.swapExchangerQuoteShown(
                assetIn: payContent.asset,
                assetOut: receiveContent.asset,
                networkIn: payContent.network,
                networkOut: receiveContent.network,
                routeKind: quote.analyticsRouteKind
            )
        )
    }
}
