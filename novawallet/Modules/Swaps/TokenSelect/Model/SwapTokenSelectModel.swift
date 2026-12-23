import Foundation

struct SwapTokenSelectItem {
    let chainAsset: ChainAsset
    let balance: Decimal?
    let value: Decimal?
    let priceData: PriceData?
    let hasAccount: Bool

    var hasBalance: Bool {
        (balance ?? 0) > 0
    }
}

struct SwapTokenSelectList {
    let yourTokens: [SwapTokenSelectItem]
    let otherTokens: [SwapTokenSelectItem]
    let notAvailable: [SwapTokenSelectItem]
    let notSwappable: [SwapTokenSelectItem]
    let balancesLoading: Bool
    let networks: [ChainModel]

    var isEmpty: Bool {
        yourTokens.isEmpty && otherTokens.isEmpty && notAvailable.isEmpty && notSwappable.isEmpty && !balancesLoading
    }
}

struct SwapTokenSelectListParams {
    let side: SwapTokenSelectionSide
    let context: SwapTokenSelectionContext
    let assetList: AssetListModel
    let wallet: MetaAccountModel
    let routeUniverse: Set<ChainAssetId>?
    let routeChains: [ChainModel.Id: ChainModel]
    let swappable: Set<ChainAssetId>?
    let query: String
    let networkFilter: Set<ChainModel.Id>
    let showsPendingBalances: Bool
    let exchangerRefusal: ExchangerRegionRefusal?
}
