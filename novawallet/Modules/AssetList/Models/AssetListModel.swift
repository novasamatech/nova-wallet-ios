import BigInt

typealias AssetListExternalBalanceResults = [ChainAssetId: Result<[ExternalAssetBalance], Error>]
typealias AssetListModelObservable = Observable<NotEqualWrapper<AssetListModel>>

struct AssetListModel {
    enum VisibilityPreferences {
        case loaded(walletId: MetaAccountModel.Id, hidden: Set<ChainAssetId>)
        case unavailable(retry: () -> Void)
    }

    let priceResult: Result<[ChainAssetId: PriceData], Error>?
    let allChains: [ChainModel.Id: ChainModel]
    let balances: [ChainAssetId: Result<AssetBalance, Error>]
    let balanceResults: [ChainAssetId: Result<BigUInt, Error>]
    let externalBalances: AssetListExternalBalanceResults?
    let chainsIncludingHidden: [ChainModel.Id: ChainModel]
    let visibility: AssetVisibility?
    let visibilityPreferences: VisibilityPreferences?

    init(
        priceResult: Result<[ChainAssetId: PriceData], Error>? = nil,
        balances: [ChainAssetId: Result<AssetBalance, Error>] = [:],
        balanceResults: [ChainAssetId: Result<BigUInt, Error>] = [:],
        allChains: [ChainModel.Id: ChainModel] = [:],
        externalBalances: AssetListExternalBalanceResults? = nil,
        chainsIncludingHidden: [ChainModel.Id: ChainModel] = [:],
        visibility: AssetVisibility? = nil,
        visibilityPreferences: VisibilityPreferences? = nil
    ) {
        self.priceResult = priceResult
        self.balances = balances
        self.balanceResults = balanceResults
        self.allChains = allChains
        self.externalBalances = externalBalances
        self.chainsIncludingHidden = chainsIncludingHidden
        self.visibility = visibility
        self.visibilityPreferences = visibilityPreferences
    }

    init(
        model: AssetListBuilderResult.Model,
        chainsIncludingHidden: [ChainModel.Id: ChainModel] = [:],
        visibility: AssetVisibility? = nil,
        visibilityPreferences: VisibilityPreferences? = nil
    ) {
        priceResult = model.priceResult
        allChains = model.allChains
        balances = model.balances
        balanceResults = model.balanceResults
        externalBalances = model.externalBalanceResult
        self.chainsIncludingHidden = chainsIncludingHidden
        self.visibility = visibility
        self.visibilityPreferences = visibilityPreferences
    }
}

extension AssetListModel {
    func chains(includingHidden: Bool) -> [ChainModel.Id: ChainModel] {
        includingHidden ? chainsIncludingHidden : allChains
    }
}
