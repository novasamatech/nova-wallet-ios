import Foundation

public extension AnalyticsEvent {
    static func swapExchangerQuoteShown(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent {
        AnalyticsEvent(
            name: .swapExchangerQuoteShown,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .routeKind: routeKind
            ]
        )
    }

    static func swapExchangerOrderCreated(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amountBucket: AmountBucket,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent {
        AnalyticsEvent(
            name: .swapExchangerOrderCreated,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .amountBucket: amountBucket,
                .routeKind: routeKind
            ]
        )
    }

    static func swapExchangerDepositSent(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amountBucket: AmountBucket,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent {
        AnalyticsEvent(
            name: .swapExchangerDepositSent,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .amountBucket: amountBucket,
                .routeKind: routeKind
            ]
        )
    }

    static func swapExchangerOrderFinal(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amountBucket: AmountBucket,
        duration: TimeInterval?,
        status: SwapExchangerOrderStatus,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent {
        AnalyticsEvent(
            name: .swapExchangerOrderFinal,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .amountBucket: amountBucket,
                .durationBucket: duration.map(DurationBucket.init(duration:)),
                .status: status,
                .routeKind: routeKind
            ]
        )
    }
}
