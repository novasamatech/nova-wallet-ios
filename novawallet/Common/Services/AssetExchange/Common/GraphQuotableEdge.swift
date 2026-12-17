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
        quote(amount: amount, direction: direction).mapped { amount in
            AssetExchangeEdgeQuote(amount: amount, details: nil)
        }
    }
}
