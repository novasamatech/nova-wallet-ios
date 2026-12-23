import Foundation
import NovaAnalytics
import NovaModuleSeam
import Operation_iOS

// Settlement and deposit monitoring finish independently. Only the analytics callback waits.
final class ExchangerOrderOutcomes {
    static let shared = ExchangerOrderOutcomes()

    private enum State {
        case signing
        case resolved(ExchangerLocalPhase)
        case waiting((ExchangerLocalPhase) -> Void)
    }

    private let lock = NSLock()
    private var deposits: [UUID: State] = [:]

    func begin(_ id: UUID) {
        lock.withLock { deposits[id] = .signing }
    }

    func resolve(_ id: UUID, phase: ExchangerLocalPhase) {
        let callback: ((ExchangerLocalPhase) -> Void)? = lock.withLock {
            switch deposits[id] {
            case let .waiting(callback):
                deposits[id] = nil
                return callback
            case .signing:
                deposits[id] = .resolved(phase)
            case .resolved, nil:
                break
            }

            return nil
        }

        callback?(phase)
    }

    func settle(_ id: UUID, persisted: ExchangerLocalPhase, completion: @escaping (ExchangerLocalPhase) -> Void) {
        let phase: ExchangerLocalPhase? = lock.withLock {
            switch deposits[id] {
            case .signing:
                deposits[id] = .waiting(completion)
                return nil
            case .waiting:
                return nil
            case let .resolved(phase):
                deposits[id] = nil
                return phase
            case nil:
                // After a restart there is no live execution to report a signing failure.
                return persisted
            }
        }

        if let phase { completion(phase) }
    }
}

final class ExchangerOrderAnalytics: AnalyticsTracking {
    struct Swap {
        let pay: AnalyticsChainAssetContent
        let receive: AnalyticsChainAssetContent
        let amountBucket: AmountBucket
    }

    private let recordId: UUID
    private let outcomes: ExchangerOrderOutcomes
    private var registeredPhase: ExchangerLocalPhase?
    let swap: Swap?
    let routeKind: SwapRouteKind

    init(
        record: SwapHistoryRecord,
        payChainAsset: ChainAsset?,
        receiveChainAsset: ChainAsset?,
        outcomes: ExchangerOrderOutcomes = .shared
    ) {
        self.outcomes = outcomes
        recordId = record.localId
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

    deinit {
        if registeredPhase == .depositSigning {
            outcomes.resolve(recordId, phase: .depositSigning)
        }
    }

    var orderCreatedEvent: AnalyticsEvent? {
        createSwapEvent(AnalyticsEvent.swapExchangerOrderCreated)
    }

    var depositSentEvent: AnalyticsEvent? {
        createSwapEvent(AnalyticsEvent.swapExchangerDepositSent)
    }

    func deliverFinalEvents(for order: ExchangerOrderRecord, send: @escaping ([AnalyticsEvent]) -> Void) {
        guard let status = SwapExchangerOrderStatus(rawValue: order.state.rawValue) else {
            return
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

        let swapResult = createSwapResultEvent(for: status, duration: duration)

        outcomes.settle(recordId, persisted: order.localPhase) { phase in
            // A rejected deposit reports its failure through SwapExecutionAnalytics.
            let result = phase == .depositFailed ? nil : swapResult
            send([finalEvent, result].compactMap { $0 })
        }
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
        guard case let .register(record) = call, let order = record.order else { return }

        if phase == .will {
            if registeredPhase == nil, order.localPhase == .depositSigning {
                outcomes.begin(recordId)
            }
            return
        }

        if registeredPhase == nil {
            trackAnalytics(orderCreatedEvent)
        } else if registeredPhase == .depositSigning, order.localPhase != .depositSigning {
            if order.localPhase == .handedOff { trackAnalytics(depositSentEvent) }
            outcomes.resolve(recordId, phase: order.localPhase)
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

            analytics.deliverFinalEvents(for: order) { events in
                events.forEach { self.trackAnalytics($0) }
            }
        }
    }
}
