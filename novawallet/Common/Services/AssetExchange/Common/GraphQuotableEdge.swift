import Foundation
import Operation_iOS

protocol GraphQuotableEdge: GraphWeightableEdgeProtocol where Node == ChainAssetId {
    func quote(amount: Balance, direction: AssetConversion.Direction) -> CompoundOperationWrapper<Balance>

    func quoteWithDetails(
        amount: Balance,
        direction: AssetConversion.Direction,
        context: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeEdgeQuote>
}

extension GraphQuotableEdge {
    func quoteWithDetails(
        amount: Balance,
        direction: AssetConversion.Direction,
        context _: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeEdgeQuote> {
        let quoteWrapper = quote(amount: amount, direction: direction)

        let mappingOperation = ClosureOperation<AssetExchangeEdgeQuote> {
            let amount = try quoteWrapper.targetOperation.extractNoCancellableResultData()

            return AssetExchangeEdgeQuote(amount: amount, details: nil)
        }

        mappingOperation.addDependency(quoteWrapper.targetOperation)

        return quoteWrapper.insertingTail(operation: mappingOperation)
    }
}
