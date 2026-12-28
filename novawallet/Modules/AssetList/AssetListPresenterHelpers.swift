import Foundation

private extension PriceData {
    func matches(_ asset: AssetModel, currencyId: Int) -> Bool {
        guard self.currencyId == nil || self.currencyId == currencyId else { return false }
        guard !identifier.isEmpty else { return true }
        guard let priceId = asset.priceId else { return false }

        return identifier == Self.createIdentifier(for: priceId, currencyId: currencyId)
    }
}

enum AssetListPresenterHelpers {
    static func createAssetAccountInfo(
        from asset: AssetListAssetModel,
        chain: ChainModel,
        maybePrices: [ChainAssetId: PriceData]?
    ) -> AssetListAssetAccountInfo {
        let assetModel = asset.chainAssetModel.asset
        let chainAssetId = ChainAssetId(chainId: chain.chainId, assetId: assetModel.assetId)
        let failed = asset.balanceResult.hasError() || asset.externalBalancesResult.hasError()

        return AssetListAssetAccountInfo(
            asset: assetModel,
            balance: failed && asset.totalAmount == 0 ? nil : asset.totalAmount,
            priceData: maybePrices?[chainAssetId].flatMap { $0.hasPositiveRate ? $0 : nil }
        )
    }

    static func headerLocks(
        from model: AssetListBuilderResult.Model,
        currencyId: Int
    ) -> [AssetListAssetAccountInfo]? {
        guard case .success? = model.locksResult, case .success? = model.holdsResult else { return nil }

        let prices = try? model.priceResult?.get()
        let externalBalances = model.externalBalanceResult ?? [:]
        var locks: [AssetListAssetAccountInfo] = []

        for id in Set(model.balanceResults.keys).union(externalBalances.keys) {
            guard let asset = model.allChains[id.chainId]?.asset(for: id.assetId) else { continue }

            let external = externalBalances[id]
            if model.balanceResults[id].hasError() || external.hasError() {
                if asset.hasPrice || prices?[id] != nil { return nil }
                continue
            }

            let locked = (try? model.balances[id]?.get().locked) ?? 0
            let totalLocked = locked + ((try? external?.get().reduce(Balance(0)) { $0 + $1.amount }) ?? 0)
            if totalLocked > 0 {
                let price = prices?[id].flatMap { $0.matches(asset, currencyId: currencyId) ? $0 : nil }
                locks.append(.init(asset: asset, balance: totalLocked, priceData: price))
            }
        }

        return locks.isEmpty ? nil : locks
    }

    static func lockInput(from model: AssetListBuilderResult.Model, currencyId: Int) -> LocksViewInput? {
        guard
            headerLocks(from: model, currencyId: currencyId) != nil,
            let locks = try? model.locksResult?.get(),
            let holds = try? model.holdsResult?.get()
        else {
            return nil
        }

        let prices = (try? model.priceResult?.get()) ?? [:]
        let hasAllBalances = model.allChains.values.allSatisfy { chain in
            chain.assets.allSatisfy { asset in
                let id = ChainAssetId(chainId: chain.chainId, assetId: asset.assetId)
                return (try? model.balanceResults[id]?.get()) != nil
            } && chain.chainAssetIdsWithExternalBalances().allSatisfy { id in
                (try? model.externalBalanceResult?[id]?.get()) != nil
            }
        }

        return LocksViewInput(
            hasAllBalances: hasAllBalances,
            prices: prices.filter { id, price in
                guard let asset = model.allChains[id.chainId]?.asset(for: id.assetId) else { return false }
                return price.matches(asset, currencyId: currencyId)
            },
            balances: model.balances.values.compactMap { try? $0.get() },
            chains: model.allChains,
            locks: locks,
            holds: holds,
            externalBalances: model.externalBalanceResult?.compactMapValues { try? $0.get() } ?? [:]
        )
    }
}

struct AssetListHeaderValuation {
    private enum Source: Hashable {
        case account(ChainAssetId)
        case external(ChainAssetId)
    }

    let wallet: MetaAccountModel?
    private var previous: [Source: AssetListAssetAccountInfo] = [:]
    private var currencyId: Int?

    init(wallet: MetaAccountModel? = nil) {
        self.wallet = wallet
    }

    func accepts(_ result: AssetListBuilderResult) -> Bool {
        wallet != nil && result.wallet == wallet
    }

    mutating func update(
        from model: AssetListBuilderResult.Model,
        currencyId: Int,
        hasHiddenAssets: Bool?
    ) -> LoadableViewModelState<Decimal> {
        if self.currencyId != currencyId {
            previous = [:]
            self.currencyId = currencyId
        }

        let prices = try? model.priceResult?.get()
        var current: [Source: AssetListAssetAccountInfo] = [:]
        var fallback: [Source: AssetListAssetAccountInfo] = [:]
        let allHidden = model.allChains.isEmpty && hasHiddenAssets == true && !model.balanceResults.isEmpty
        var confirmedZero = allHidden || (!model.allChains.isEmpty && model.priceResult != nil)

        func include(_ source: Source, asset: AssetModel, balance: Balance?, price: PriceData?) {
            guard balance != 0 else { return }
            confirmedZero = false

            let quote = price.flatMap { $0.matches(asset, currencyId: currencyId) && $0.hasPositiveRate ? $0 : nil }
            if let balance, let quote {
                current[source] = .init(asset: asset, balance: balance, priceData: quote)
            } else if let last = previous[source], last.asset.priceId == asset.priceId,
                      last.asset.precision == asset.precision {
                fallback[source] = .init(
                    asset: asset, balance: balance ?? last.balance, priceData: quote ?? last.priceData
                )
            }
        }

        for chain in model.allChains.values {
            let externalIds = chain.chainAssetIdsWithExternalBalances()
            for asset in chain.assets {
                let id = ChainAssetId(chainId: chain.chainId, assetId: asset.assetId)
                let balance = try? model.balanceResults[id]?.get()
                include(.account(id), asset: asset, balance: balance, price: prices?[id])

                if externalIds.contains(id) {
                    let external = try? model.externalBalanceResult?[id]?.get().reduce(Balance(0)) { $0 + $1.amount }
                    include(.external(id), asset: asset, balance: external, price: prices?[id])
                }
            }
        }

        // A live subtotal replaces the entire previous set, even if some subscriptions failed.
        previous = current.isEmpty ? fallback : current
        guard !previous.isEmpty, let total = AssetListAssetAccountInfo.total(from: Array(previous.values)) else {
            return confirmedZero ? .loaded(value: 0) : .loading
        }

        return current.isEmpty ? .cached(value: total) : .loaded(value: total)
    }
}
