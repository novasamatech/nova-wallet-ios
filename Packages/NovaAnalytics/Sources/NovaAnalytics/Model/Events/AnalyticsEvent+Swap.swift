import Foundation

public extension AnalyticsEvent {
    static func swapScreenOpened(source: SwapSource) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapScreenOpened, properties: [.source: source])
    }

    static func swapNetworkFilterChanged(
        source: SwapNetworkFilterSource,
        mode: SwapNetworkFilterMode
    ) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapNetworkFilterChanged, properties: [.source: source, .mode: mode])
    }

    static func swapTokenPickerLoadFailed(side: SwapTokenPickerSide, reason: SwapLoadFailureReason) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapTokenPickerLoadFailed, properties: [.side: side, .reason: reason])
    }

    static func swapQuoteFailed(reason: SwapLoadFailureReason) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapQuoteFailed, properties: [.reason: reason])
    }

    static func swapInitiated(
        source: SwapSource,
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amount: Decimal,
        price: Decimal?,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent? {
        guard let amountBucket = AmountBucket(amount: amount, price: price) else {
            return nil
        }

        return AnalyticsEvent(
            name: .swapInitiated,
            properties: [
                .source: source,
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .assetInCategory: AssetCategoryClassifier.classify(assetIn.stringValue),
                .assetOutCategory: AssetCategoryClassifier.classify(assetOut.stringValue),
                .amountBucket: amountBucket,
                .routeKind: routeKind
            ]
        )
    }

    static func swapConfirmed(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amount: Decimal,
        price: Decimal?,
        slippage: Decimal,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent? {
        guard let amountBucket = AmountBucket(amount: amount, price: price) else {
            return nil
        }

        return AnalyticsEvent(
            name: .swapConfirmed,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .amountBucket: amountBucket,
                .slippageBucket: SlippageBucket(percent: slippage),
                .routeKind: routeKind
            ]
        )
    }

    static func swapCompleted(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amount: Decimal,
        price: Decimal?,
        duration: TimeInterval,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent? {
        guard let amountBucket = AmountBucket(amount: amount, price: price) else {
            return nil
        }

        return swapCompleted(
            assetIn: assetIn,
            assetOut: assetOut,
            networkIn: networkIn,
            networkOut: networkOut,
            amountBucket: amountBucket,
            duration: duration,
            routeKind: routeKind
        )
    }

    static func swapCompleted(
        assetIn: AnalyticsContentValue,
        assetOut: AnalyticsContentValue,
        networkIn: AnalyticsContentValue,
        networkOut: AnalyticsContentValue,
        amountBucket: AmountBucket,
        duration: TimeInterval,
        routeKind: SwapRouteKind
    ) -> AnalyticsEvent {
        AnalyticsEvent(
            name: .swapCompleted,
            properties: [
                .assetIn: assetIn,
                .assetOut: assetOut,
                .networkIn: networkIn,
                .networkOut: networkOut,
                .amountBucket: amountBucket,
                .durationBucket: DurationBucket(duration: duration),
                .routeKind: routeKind
            ]
        )
    }

    static func swapFailed(reason: SwapFailureReason, routeKind: SwapRouteKind) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapFailed, properties: [.reason: reason, .routeKind: routeKind])
    }

    static func swapAbandoned(stage: SwapStage) -> AnalyticsEvent {
        AnalyticsEvent(name: .swapAbandoned, properties: [.stage: stage])
    }
}
