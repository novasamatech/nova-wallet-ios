import Foundation

enum AssetListPresenterHelpers {
    static func createAssetAccountInfo(
        from asset: AssetListAssetModel,
        chain: ChainModel,
        maybePrices: [ChainAssetId: PriceData]?
    ) -> AssetListAssetAccountInfo {
        let assetModel = asset.chainAssetModel.asset
        let chainAssetId = ChainAssetId(chainId: chain.chainId, assetId: assetModel.assetId)

        return AssetListAssetAccountInfo(
            asset: assetModel,
            balance: totalBalance(asset.balanceResult, external: asset.externalBalancesResult),
            priceData: maybePrices?[chainAssetId].flatMap { $0.hasPositiveRate ? $0 : nil }
        )
    }

    private static func totalBalance(
        _ balance: Result<Balance, Error>?,
        external: Result<Balance, Error>?
    ) -> Balance? {
        guard balance != nil || external != nil else { return nil }

        return try? (balance?.get() ?? 0) + (external?.get() ?? 0)
    }

    static func headerPrices(
        from model: AssetListBuilderResult.Model
    ) -> (prices: LoadableViewModelState<[AssetListAssetAccountInfo]>?, locks: [AssetListAssetAccountInfo]?) {
        guard let priceResult = model.priceResult, !model.balanceResults.isEmpty else {
            return (nil, nil)
        }

        let prices = (try? priceResult.get()) ?? [:]
        let externalBalances = model.externalBalanceResult ?? [:]
        var balances: [AssetListAssetAccountInfo] = []
        var locks: [AssetListAssetAccountInfo] = []
        var hasFailedBalance = false

        for id in Set(model.balanceResults.keys).union(externalBalances.keys) {
            guard let asset = model.allChains[id.chainId]?.asset(for: id.assetId) else {
                continue
            }

            let external = externalBalances[id]?.map { $0.reduce(Balance(0)) { $0 + $1.amount } }
            guard let balance = totalBalance(model.balanceResults[id], external: external) else {
                if asset.hasPrice || prices[id] != nil {
                    hasFailedBalance = true
                    balances.append(.init(asset: asset, balance: nil, priceData: prices[id]))
                }
                continue
            }

            if balance > 0 {
                balances.append(.init(asset: asset, balance: balance, priceData: prices[id]))
            }

            let locked = (try? model.balances[id]?.get().locked) ?? 0
            let totalLocked = locked + ((try? external?.get()) ?? 0)
            if totalLocked > 0 {
                locks.append(.init(asset: asset, balance: totalLocked, priceData: prices[id]))
            }
        }

        guard
            !hasFailedBalance, !locks.isEmpty,
            case .success? = model.locksResult,
            case .success? = model.holdsResult
        else {
            return (.loaded(value: balances), nil)
        }

        return (.loaded(value: balances), locks)
    }

    static func lockInput(from model: AssetListBuilderResult.Model) -> LocksViewInput? {
        guard
            headerPrices(from: model).locks != nil,
            let locks = try? model.locksResult?.get(),
            let holds = try? model.holdsResult?.get()
        else {
            return nil
        }

        return LocksViewInput(
            prices: (try? model.priceResult?.get()) ?? [:],
            balances: model.balances.values.compactMap { try? $0.get() },
            chains: model.allChains,
            locks: locks,
            holds: holds,
            externalBalances: model.externalBalanceResult?.compactMapValues { try? $0.get() } ?? [:]
        )
    }
}
