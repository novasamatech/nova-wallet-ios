import Foundation
import NovaAnalytics

enum SwapFunnel: AnalyticsFunnelFamily {
    struct Quote {
        let pay: AnalyticsChainAssetContent?
        let receive: AnalyticsChainAssetContent?
        let route: SwapRouteKind
        let amount: Decimal
        private let payAssetId: ChainAssetId
        private let prices: AssetExchangePriceStoring

        var price: Decimal? {
            prices.displayPrice(for: payAssetId)?.analyticsRate
        }

        init(pay: ChainAsset, receive: ChainAsset, quote: AssetExchangeQuote, prices: AssetExchangePriceStoring) {
            self.pay = AnalyticsChainAssetContent(chainAsset: pay)
            self.receive = AnalyticsChainAssetContent(chainAsset: receive)
            amount = quote.route.amountIn.decimal(precision: pay.asset.precision)
            self.prices = prices
            payAssetId = pay.chainAssetId
            route = quote.analyticsRouteKind
        }
    }

    struct Subject {
        var quote: Quote?
        var source: SwapSource?
        var slippage: Decimal?
        var startedAt: Date?
    }

    static func initiated(_ attempt: Subject) -> AnalyticsEvent? {
        guard let source = attempt.source, let swap = attempt.quote,
              let pay = swap.pay, let receive = swap.receive else {
            return nil
        }

        return .swapInitiated(
            source: source,
            assetIn: pay.asset, assetOut: receive.asset,
            networkIn: pay.network, networkOut: receive.network,
            amount: swap.amount, price: swap.price, routeKind: swap.route
        )
    }

    static func confirmed(_ attempt: Subject) -> AnalyticsEvent? {
        guard let slippage = attempt.slippage, let swap = attempt.quote,
              let pay = swap.pay, let receive = swap.receive else {
            return nil
        }

        return .swapConfirmed(
            assetIn: pay.asset, assetOut: receive.asset,
            networkIn: pay.network, networkOut: receive.network,
            amount: swap.amount, price: swap.price, slippage: slippage, routeKind: swap.route
        )
    }

    static func completed(_ attempt: Subject) -> AnalyticsEvent? {
        guard let start = attempt.startedAt, let swap = attempt.quote,
              let pay = swap.pay, let receive = swap.receive else {
            return nil
        }

        return .swapCompleted(
            assetIn: pay.asset, assetOut: receive.asset,
            networkIn: pay.network, networkOut: receive.network,
            amount: swap.amount, price: swap.price, duration: Date().timeIntervalSince(start), routeKind: swap.route
        )
    }

    static func failed(_ attempt: Subject, error: Error) -> AnalyticsEvent? {
        attempt.quote.map { .swapFailed(reason: error.analyticsSwapFailureReason, routeKind: $0.route) }
    }

    static func abandoned(_: Subject, stage: SwapStage) -> AnalyticsEvent? {
        .swapAbandoned(stage: stage)
    }
}
