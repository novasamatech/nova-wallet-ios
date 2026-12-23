import Foundation
import NovaAnalytics
import NovaModuleSeam
import Operation_iOS

final class ExchangerOrderAnalytics: AnalyticsTracking {
    struct Swap {
        let pay: AnalyticsChainAssetContent
        let receive: AnalyticsChainAssetContent
        let amountBucket: AmountBucket
    }

    private var registeredPhase: ExchangerLocalPhase?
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

    func createFinalEvents(for order: ExchangerOrderRecord) -> [AnalyticsEvent] {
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

        // Execution owns signing failures, including an expiry while the signer is open.
        let depositObserved = order.hasDepositEvidence || status == .completed || status == .refunded
        let reportsSwapResult = order.localPhase == .handedOff ||
            (order.localPhase == .depositSigning && depositObserved)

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

extension ExchangerExecutionContext {
    func amountBucket(of amount: Balance, in chainAssetId: ChainAssetId) -> String? {
        guard let chainAsset = chainAsset(for: chainAssetId) else {
            return nil
        }

        return AmountBucket(
            amount: amount.decimal(precision: chainAsset.asset.precision),
            rate: priceStore.fetchPrice(for: chainAssetId)?.analyticsRate
        )?.rawValue
    }
}

extension ExchangerOrderAnalytics: ExchangerOrderRegisteringObserver {
    func observe(_ call: ExchangerOrderRegisteringCall, phase: ModuleSeamPhase) {
        guard phase == .did, case let .register(record) = call, let order = record.order else { return }

        // The first registration is the saved order, even when verification rejected its deposit.
        if registeredPhase == nil {
            trackAnalytics(orderCreatedEvent)
        } else if registeredPhase == .depositSigning, order.localPhase == .handedOff {
            trackAnalytics(depositSentEvent)
        }

        registeredPhase = order.localPhase
    }
}

final class ExchangerSettlementAnalytics: AnalyticsTracking, ExchangerOrderSettlementOutputObserver {
    private let chainRegistry: ChainRegistryProtocol
    private let operationQueue: OperationQueue

    init(chainRegistry: ChainRegistryProtocol, operationQueue: OperationQueue) {
        self.chainRegistry = chainRegistry
        self.operationQueue = operationQueue
    }

    func observe(_ call: ExchangerOrderSettlementOutputCall, phase: ModuleSeamPhase) {
        guard phase == .did, case let .didFinishSettlement(_, .success(record?)) = call else { return }

        reportFinal(of: record)
    }

    private func reportFinal(of record: SwapHistoryRecord) {
        guard let order = record.order else {
            return
        }

        let payWrapper = chainRegistry.asyncWaitChainAssetOrError(for: record.payChainAssetId)
        let receiveWrapper = chainRegistry.asyncWaitChainAssetOrError(for: record.receiveChainAssetId)

        let analyticsOperation = ClosureOperation<ExchangerOrderAnalytics> {
            try ExchangerOrderAnalytics(
                record: record,
                payChainAsset: payWrapper.targetOperation.extractNoCancellableResultData(),
                receiveChainAsset: receiveWrapper.targetOperation.extractNoCancellableResultData()
            )
        }

        analyticsOperation.addDependency(payWrapper.targetOperation)
        analyticsOperation.addDependency(receiveWrapper.targetOperation)

        execute(
            wrapper: CompoundOperationWrapper(
                targetOperation: analyticsOperation,
                dependencies: payWrapper.allOperations + receiveWrapper.allOperations
            ),
            inOperationQueue: operationQueue,
            runningCallbackIn: nil
        ) { result in
            let analytics = (try? result.get())
                ?? ExchangerOrderAnalytics(record: record, payChainAsset: nil, receiveChainAsset: nil)

            analytics.createFinalEvents(for: order).forEach { self.trackAnalytics($0) }
        }
    }
}
