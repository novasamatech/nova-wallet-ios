import Foundation
import NovaAnalytics

struct ExchangerOrderAnalytics {
    struct Swap {
        let pay: AnalyticsChainAssetContent
        let receive: AnalyticsChainAssetContent
        let amountBucket: AmountBucket
    }

    let swap: Swap?
    let routeKind: SwapRouteKind

    init(record: SwapHistoryRecord, payChainAsset: ChainAsset?, receiveChainAsset: ChainAsset?) {
        routeKind = record.routeKind.analyticsRouteKind

        guard
            let pay = payChainAsset.flatMap(AnalyticsChainAssetContent.init(chainAsset:)),
            let receive = receiveChainAsset.flatMap(AnalyticsChainAssetContent.init(chainAsset:)),
            let amountBucket = record.analyticsAmountBucket.flatMap(AmountBucket.init(rawValue:)) else {
            swap = nil
            return
        }

        swap = Swap(pay: pay, receive: receive, amountBucket: amountBucket)
    }

    var orderCreatedEvent: AnalyticsEvent? {
        createSwapEvent(AnalyticsEvent.swapExchangerOrderCreated)
    }

    var depositSentEvent: AnalyticsEvent? {
        createSwapEvent(AnalyticsEvent.swapExchangerDepositSent)
    }

    func createFinalEvents(for order: ExchangerOrderRecord, reportsSwapResult: Bool) -> [AnalyticsEvent] {
        guard let status = SwapExchangerOrderStatus(rawValue: order.state.rawValue) else {
            return []
        }

        let duration = order.tracked.analyticsDuration

        let finalEvent = swap.map {
            AnalyticsEvent.swapExchangerOrderFinal(
                assetIn: $0.pay.asset,
                assetOut: $0.receive.asset,
                networkIn: $0.pay.network,
                networkOut: $0.receive.network,
                amountBucket: $0.amountBucket,
                duration: duration,
                status: status,
                routeKind: routeKind
            )
        }

        guard reportsSwapResult else {
            return [finalEvent].compactMap { $0 }
        }

        return [finalEvent, createSwapResultEvent(for: status, duration: duration)].compactMap { $0 }
    }
}

private extension ExchangerOrderAnalytics {
    typealias Value = AnalyticsContentValue
    typealias SwapEventBuilder = (Value, Value, Value, Value, AmountBucket, SwapRouteKind) -> AnalyticsEvent

    func createSwapEvent(_ build: SwapEventBuilder) -> AnalyticsEvent? {
        swap.map {
            build($0.pay.asset, $0.receive.asset, $0.pay.network, $0.receive.network, $0.amountBucket, routeKind)
        }
    }

    func createSwapResultEvent(for status: SwapExchangerOrderStatus, duration: TimeInterval?) -> AnalyticsEvent? {
        guard status == .completed else {
            return .swapFailed(reason: .unknown, routeKind: routeKind)
        }

        guard let swap, let duration else {
            return nil
        }

        return .swapCompleted(
            assetIn: swap.pay.asset,
            assetOut: swap.receive.asset,
            networkIn: swap.pay.network,
            networkOut: swap.receive.network,
            amountBucket: swap.amountBucket,
            duration: duration,
            routeKind: routeKind
        )
    }
}

private extension ExchangerOrderTrackedState {
    var analyticsDuration: TimeInterval? {
        guard let createdAt, let updatedAt else {
            return nil
        }

        return updatedAt.timeIntervalSince(createdAt)
    }
}
