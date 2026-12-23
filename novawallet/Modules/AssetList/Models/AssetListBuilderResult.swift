import Foundation
import BigInt
import Operation_iOS

struct AssetListBuilderResult {
    struct Model {
        let chainGroups: [AssetListChainGroupModel]
        let assetGroups: [AssetListAssetGroupModel]
        let groupListsByChain: [ChainModel.Id: [AssetListAssetModel]]
        let groupListsByAsset: [AssetModel.Symbol: [AssetListAssetModel]]
        let priceResult: Result<[ChainAssetId: PriceData], Error>?
        let balanceResults: [ChainAssetId: Result<BigUInt, Error>]
        let allChains: [ChainModel.Id: ChainModel]
        let balances: [ChainAssetId: Result<AssetBalance, Error>]
        let externalBalanceResult: AssetListExternalBalanceResults?
        private(set) var nfts: [NftModel]
        private(set) var pendingOperations: [Multisig.PendingOperation]
        let locksResult: Result<[AssetLock], Error>?
        let holdsResult: Result<[AssetHold], Error>?

        init(
            chainGroups: [AssetListChainGroupModel] = [],
            assetGroups: [AssetListAssetGroupModel] = [],
            groupListsByChain: [ChainModel.Id: [AssetListAssetModel]] = [:],
            groupListsByAsset: [AssetModel.Symbol: [AssetListAssetModel]] = [:],
            priceResult: Result<[ChainAssetId: PriceData], Error>? = nil,
            balanceResults: [ChainAssetId: Result<BigUInt, Error>] = [:],
            allChains: [ChainModel.Id: ChainModel] = [:],
            balances: [ChainAssetId: Result<AssetBalance, Error>] = [:],
            externalBalanceResult: AssetListExternalBalanceResults? = nil,
            nfts: [NftModel] = [],
            pendingOperations: [Multisig.PendingOperation] = [],
            locksResult: Result<[AssetLock], Error>? = nil,
            holdsResult: Result<[AssetHold], Error>? = nil
        ) {
            self.chainGroups = chainGroups
            self.assetGroups = assetGroups
            self.groupListsByChain = groupListsByChain
            self.groupListsByAsset = groupListsByAsset
            self.priceResult = priceResult
            self.balanceResults = balanceResults
            self.allChains = allChains
            self.balances = balances
            self.externalBalanceResult = externalBalanceResult
            self.nfts = nfts
            self.pendingOperations = pendingOperations
            self.locksResult = locksResult
            self.holdsResult = holdsResult
        }

        func replacing(nfts: [NftModel]) -> Model {
            var model = self
            model.nfts = nfts
            return model
        }

        func replacing(pendingOperations: [Multisig.PendingOperation]) -> Model {
            var model = self
            model.pendingOperations = pendingOperations
            return model
        }

        func hasSwaps() -> Bool {
            allChains.values.contains { chain in
                guard chain.hasSwaps else {
                    return false
                }
                return chain.assets.contains { asset in
                    let chainAssetId = ChainAssetId(chainId: chain.chainId, assetId: asset.assetId)
                    if case .success = balanceResults[chainAssetId] {
                        return true
                    } else {
                        return false
                    }
                }
            }
        }

        func hasGifts() -> Bool {
            !allChains.isEmpty
        }
    }

    enum ChangeKind {
        case reload
        case nfts
        case pendingOperations
    }

    let walletId: MetaAccountModel.Id?
    let model: Model
    let changeKind: ChangeKind
}
