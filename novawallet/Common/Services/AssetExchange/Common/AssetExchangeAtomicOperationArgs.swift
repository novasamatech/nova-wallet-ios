import Foundation

struct AssetExchangeAtomicOperationArgs {
    let swapLimit: AssetExchangeSwapLimit
    let feeAsset: ChainAssetId
    let commission: AssetExchangeCommission?
    let isFirst: Bool
    var runEstimation: AssetExchangeFee?
    var runNetworkFee: Balance?
    var runSwapRecordId: UUID?
}
