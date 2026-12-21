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
    // The rate is always 1:1. The runtime reports, per side, how much of that asset a trade can produce:
    // free underlying for the reserve, supply-cap headroom for the aToken, so the output side bounds the amount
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
