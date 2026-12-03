import Foundation
import Operation_iOS
import BigInt

final class HydraAaveSwapQuoteFactory {
    let flowState: HydraAaveFlowState

    init(flowState: HydraAaveFlowState) {
        self.flowState = flowState
    }
}

private extension HydraAaveSwapQuoteFactory {
    func createQuoteStateWrapper(
        for remoteSwapPair: HydraDx.RemoteSwapPair
    ) -> CompoundOperationWrapper<HydraAave.PoolData> {
        let quoteService = flowState.setupQuoteService(for: remoteSwapPair)

        let operation = quoteService.createFetchOperation()

        return CompoundOperationWrapper(targetOperation: operation)
    }
}

extension HydraAaveSwapQuoteFactory {
    // The rate is always 1:1 and in both directions the output asset is the one that leaves the pool,
    // so the amount is bounded by the output asset's liquidity, whatever is available of the input one
    static func calculateQuote(
        for args: HydraExchange.QuoteArgs,
        remoteState: HydraAave.PoolData
    ) throws -> Balance {
        guard
            let liquidityOut = remoteState.findPoolTokenLiquidity(for: args.assetOut),
            args.amount <= liquidityOut else {
            throw AssetConversionOperationError.quoteCalcFailed
        }

        return args.amount
    }

    func quote(for args: HydraExchange.QuoteArgs) -> CompoundOperationWrapper<Balance> {
        let remotePair = HydraDx.RemoteSwapPair(assetIn: args.assetIn, assetOut: args.assetOut)
        let quoteStateWrapper = createQuoteStateWrapper(for: remotePair)

        let calculateOperation = ClosureOperation<Balance> {
            let quoteState = try quoteStateWrapper.targetOperation.extractNoCancellableResultData()

            return try Self.calculateQuote(for: args, remoteState: quoteState)
        }

        calculateOperation.addDependency(quoteStateWrapper.targetOperation)

        return quoteStateWrapper.insertingTail(operation: calculateOperation)
    }
}
