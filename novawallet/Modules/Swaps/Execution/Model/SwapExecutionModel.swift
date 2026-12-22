import Foundation

struct SwapExecutionModel {
    let chainAssetIn: ChainAsset
    let chainAssetOut: ChainAsset
    let feeAsset: ChainAsset
    let quote: AssetExchangeQuote
    let fee: AssetExchangeFee
}

extension SwapExecutionModel {
    func totalFeeInFeeAsset(priceStore: AssetExchangePriceStoring) -> Balance? {
        fee.totalInFeeAsset(feeAsset, matching: quote.metaOperations, priceStore: priceStore)
    }
}
