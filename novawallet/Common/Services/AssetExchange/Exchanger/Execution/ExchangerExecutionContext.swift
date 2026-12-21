import Foundation
import NovaAnalytics

enum ExchangerExecutionError: Error {
    case handOffRequired
    case delayedExecutionUnsupported
    case continuationUnsupported
    case noReceiveAccount
    case noRefundAccount
}

struct ExchangerExecutionContext {
    let wallet: MetaAccountModel
    let apiClient: ExchangerApiClientProtocol
    let availability: ExchangerAvailabilityProtocol
    let store: SwapHistoryStoreProtocol
    let tracker: ExchangerOrderTracking
    let depositHostFactory: ExchangerDepositHostFactoryProtocol
    let chainRegistry: ChainRegistryProtocol
    let priceStore: AssetExchangePriceStoring
    let operationQueue: OperationQueue
    let timeProvider: () -> Date
    let logger: LoggerProtocol
}

extension ExchangerExecutionContext {
    func chainAsset(for chainAssetId: ChainAssetId) -> ChainAsset? {
        chainRegistry.getChain(for: chainAssetId.chainId)?.chainAsset(for: chainAssetId.assetId)
    }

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

struct ExchangerExecutionPlan {
    let host: ExchangerDepositHosting
    let orderRequest: ExchangerOrderRequest
}

struct ExchangerPersistedOrder {
    let record: SwapHistoryRecord
    let order: ExchangerOrderRecord
    let verificationError: Error?
    let analytics: ExchangerOrderAnalytics
}

extension ExchangerPersistedOrder {
    init(
        createdOrder: ExchangerCreatedOrder,
        plan: ExchangerExecutionPlan,
        networkFee: Balance,
        context: ExchangerExecutionContext,
        operationArgs: AssetExchangeAtomicOperationArgs
    ) {
        let request = plan.orderRequest
        let now = context.timeProvider()

        do {
            try ExchangerOrderVerifier.verify(
                createdOrder,
                against: request,
                reviewed: Self.reviewedExchangerAmounts(in: operationArgs.runEstimation),
                band: .standard
            )
            verificationError = nil
        } catch {
            verificationError = error
        }

        order = ExchangerOrderRecord(
            orderId: createdOrder.orderId,
            orderKey: createdOrder.orderKey,
            payAsset: request.payAsset.chainAssetId,
            receiveAsset: request.receiveAsset.chainAssetId,
            payAmount: createdOrder.sentPayAmount,
            depositAddress: createdOrder.depositAddress,
            payoutAddress: request.payoutAddress,
            refundAddress: request.refundAddress,
            localPhase: verificationError == nil ? .depositSigning : .depositFailed,
            tracked: ExchangerOrderTrackedState(
                state: createdOrder.state,
                pollAfterSeconds: createdOrder.pollAfterSeconds,
                nextCheckAt: now.addingTimeInterval(TimeInterval(createdOrder.pollAfterSeconds)),
                stageReachedAt: createdOrder.state == .awaitingDeposit ? [createdOrder.state.rawValue: now] : [:]
            )
        )

        record = SwapHistoryRecord(
            createdOrder: createdOrder,
            order: order,
            plan: plan,
            networkFee: networkFee,
            operationArgs: operationArgs,
            context: context,
            createdAt: now
        )

        analytics = ExchangerOrderAnalytics(
            record: record,
            payChainAsset: context.chainAsset(for: record.payChainAssetId),
            receiveChainAsset: request.receiveAsset
        )
    }

    func replacingDeposit(phase: ExchangerLocalPhase, txHash: String?) -> SwapHistoryRecord {
        var updated = record
        updated.order?.localPhase = phase
        updated.order?.depositTxHash = txHash

        return updated
    }
}

private extension ExchangerPersistedOrder {
    static func reviewedExchangerAmounts(in estimation: AssetExchangeFee?) -> ExchangerRateBand.Amounts? {
        estimation?.route.items.lazy.compactMap { item -> ExchangerRateBand.Amounts? in
            guard case let .exchanger(quote) = item.details else {
                return nil
            }

            return ExchangerRateBand.Amounts(pay: quote.payAmount, receive: quote.receiveEstimate)
        }.first
    }
}
