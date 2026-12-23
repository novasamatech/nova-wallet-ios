import Foundation
import BigInt

struct AssetListState {
    let priceResult: Result<[ChainAssetId: PriceData], Error>?
    let balanceResults: [ChainAssetId: Result<BigUInt, Error>]
    let allChains: [ChainModel.Id: ChainModel]
    let externalBalances: AssetListExternalBalanceResults?
    let defaultRank: [ChainAssetId: Int]

    init(
        priceResult: Result<[ChainAssetId: PriceData], Error>? = nil,
        balanceResults: [ChainAssetId: Result<BigUInt, Error>] = [:],
        allChains: [ChainModel.Id: ChainModel] = [:],
        externalBalances: AssetListExternalBalanceResults? = nil,
        defaultRank: [ChainAssetId: Int] = [:]
    ) {
        self.priceResult = priceResult
        self.balanceResults = balanceResults
        self.allChains = allChains
        self.externalBalances = externalBalances
        self.defaultRank = defaultRank
    }

    init(model: AssetListBuilderResult.Model) {
        priceResult = model.priceResult
        balanceResults = model.balanceResults
        allChains = model.allChains
        externalBalances = model.externalBalanceResult
        defaultRank = [:]
    }

    func chainAsset(for chainAssetId: ChainAssetId) -> ChainAsset? {
        let chainId = chainAssetId.chainId
        let assetId = chainAssetId.assetId

        guard let chain = allChains[chainId],
              let asset = chain.assets.first(where: { $0.assetId == assetId }) else {
            return nil
        }

        return .init(chain: chain, asset: asset)
    }
}
