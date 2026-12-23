import Foundation

extension SwapHistoryRecord {
    init(
        createdOrder: ExchangerCreatedOrder,
        order: ExchangerOrderRecord,
        plan: ExchangerExecutionPlan,
        networkFee: Balance,
        operationArgs: AssetExchangeAtomicOperationArgs,
        context: ExchangerExecutionContext,
        createdAt: Date
    ) {
        let request = plan.orderRequest

        if
            !operationArgs.isFirst,
            let estimation = operationArgs.runEstimation,
            let runRecord = SwapHistoryRecord(
                onChainFee: estimation,
                networkFee: operationArgs.runNetworkFee,
                metaId: context.wallet.metaId,
                createdAt: createdAt,
                localId: operationArgs.runSwapRecordId ?? UUID()
            ) {
            self = runRecord
        } else {
            let estimation = operationArgs.runEstimation
            let fees = estimation?.operationFees.first?.groupedAmountByAsset()

            self.init(
                localId: UUID(),
                metaId: context.wallet.metaId,
                createdAt: createdAt,
                payChainAssetId: request.payAsset.chainAssetId,
                receiveChainAssetId: request.receiveAsset.chainAssetId,
                feeChainAssetId: operationArgs.feeAsset,
                amountIn: request.payAmount,
                amountOutEstimate: createdOrder.receiveEstimate,
                networkFee: estimation == nil ? networkFee : operationArgs.runNetworkFee,
                routeKind: .exchanger,
                legs: [SwapHistoryLeg(assetOut: request.receiveAsset.chainAssetId, label: .exchange, networkFees: fees)]
            )
        }

        amountOutEstimate = createdOrder.receiveEstimate
        analyticsAmountBucket = context.amountBucket(of: amountIn, in: payChainAssetId)
        self.order = order
    }
}
