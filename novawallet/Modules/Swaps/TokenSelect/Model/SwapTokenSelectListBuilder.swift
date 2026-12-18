import Foundation

enum SwapTokenSelectListBuilder {
    static func build(from params: SwapTokenSelectListParams) -> SwapTokenSelectList? {
        guard let universe = createUniverse(from: params) else {
            return nil
        }

        let filteredAssets = AssetSearchBuilder.search(
            in: filter(universe, by: params.networkFilter),
            query: params.query
        )

        let rank = params.assetList.visibility?.defaults.rank ?? [:]

        let items = filteredAssets
            .map { createItem(for: $0, params: params) }
            .sorted { compare($0, $1, rank: rank) }

        let notAvailable = AssetSearchBuilder.search(
            in: filter(createNotAvailable(from: params), by: params.networkFilter),
            query: params.query
        )
        .map { createItem(for: $0, params: params) }
        .sorted { compare($0, $1, rank: rank) }

        let notAvailableIds = Set(notAvailable.map(\.chainAsset.chainAssetId))

        var yourTokens: [SwapTokenSelectItem] = []
        var otherTokens: [SwapTokenSelectItem] = []
        var notSwappable: [SwapTokenSelectItem] = []

        let swappable = params.context.counterpart != nil ? params.swappable : nil

        for item in items where !notAvailableIds.contains(item.chainAsset.chainAssetId) {
            if let swappable, item.hasAccount, !swappable.contains(item.chainAsset.chainAssetId) {
                notSwappable.append(item)
            } else if item.hasBalance {
                yourTokens.append(item)
            } else {
                otherTokens.append(item)
            }
        }

        return SwapTokenSelectList(
            yourTokens: yourTokens,
            otherTokens: otherTokens,
            notAvailable: notAvailable,
            notSwappable: notSwappable,
            balancesLoading: params.showsPendingBalances
                && hasPendingBalances(in: filteredAssets, assetList: params.assetList),
            networks: extractNetworks(from: universe)
        )
    }

    static func relayChainIds(in chains: [ChainModel]) -> Set<ChainModel.Id> {
        Set(chains.compactMap(\.parentId)).union([KnowChainId.polkadot, KnowChainId.kusama])
    }
}

// MARK: Private

private extension SwapTokenSelectListBuilder {
    static func createUniverse(from params: SwapTokenSelectListParams) -> [ChainAsset]? {
        guard
            let routeUniverse = params.routeUniverse,
            params.side == .receive || params.assetList.visibility != nil else {
            return nil
        }

        let relayIds = relayChainIds(from: params)
        let counterpartId = params.context.counterpart?.chainAssetId

        return createShownChainAssets(from: params)
            .filter { !relayIds.contains($0.chain.chainId) && !isPaused($0.chain) }
            .filter { $0.chainAssetId != counterpartId && routeUniverse.contains($0.chainAssetId) }
    }

    static func createNotAvailable(from params: SwapTokenSelectListParams) -> [ChainAsset] {
        guard let refusal = params.exchangerRefusal, let routeUniverse = params.routeUniverse else {
            return []
        }

        let relayIds = relayChainIds(from: params)
        let counterpartId = params.context.counterpart?.chainAssetId

        let candidates = refusal.assets.values
            .filter { params.side == .pay ? $0.canSend : $0.canReceive }
            .map(\.chainAsset)

        return candidates.filter { chainAsset in
            let chainAssetId = chainAsset.chainAssetId

            guard
                chainAssetId != counterpartId,
                isShown(chainAsset, params: params),
                !relayIds.contains(chainAssetId.chainId),
                !isPaused(chainAsset.chain) else {
                return false
            }

            guard let counterpartId else {
                return !routeUniverse.contains(chainAssetId)
            }

            guard let swappable = params.swappable, !swappable.contains(chainAssetId) else {
                return false
            }

            return switch params.side {
            case .pay:
                refusal.refuses(pay: chainAssetId, receive: counterpartId)
            case .receive:
                refusal.refuses(pay: counterpartId, receive: chainAssetId)
            }
        }
    }

    static func createShownChainAssets(from params: SwapTokenSelectListParams) -> [ChainAsset] {
        params.routeChains
            .merging(params.assetList.chainsIncludingHidden) { _, accountChain in accountChain }
            .values
            .flatMap { $0.chainAssets() }
            .filter { isShown($0, params: params) }
    }

    static func isShown(_ chainAsset: ChainAsset, params: SwapTokenSelectListParams) -> Bool {
        let chainAssetId = chainAsset.chainAssetId

        if params.side == .pay {
            guard
                case let .loaded(walletId, hidden) = params.assetList.visibilityPreferences,
                walletId == params.wallet.metaId, !hidden.contains(chainAssetId) else {
                return false
            }
        }

        let accountChain = params.assetList.chainsIncludingHidden[chainAssetId.chainId]

        if accountChain?.asset(for: chainAssetId.assetId) != nil {
            return true
        }

        return chainAsset.chain.syncMode.enabled() && !hasAccount(on: chainAsset.chain, wallet: params.wallet)
    }

    static func relayChainIds(from params: SwapTokenSelectListParams) -> Set<ChainModel.Id> {
        relayChainIds(in: Array(params.assetList.chainsIncludingHidden.values) + Array(params.routeChains.values))
    }

    static func hasAccount(on chain: ChainModel, wallet: MetaAccountModel) -> Bool {
        wallet.fetch(for: chain.accountRequest()) != nil
    }

    static func isPaused(_ chain: ChainModel) -> Bool {
        chain.name.range(of: Constants.pausedNetworkMarker, options: .caseInsensitive) != nil
    }

    static func filter(_ chainAssets: [ChainAsset], by networkIds: Set<ChainModel.Id>) -> [ChainAsset] {
        guard !networkIds.isEmpty else {
            return chainAssets
        }

        return chainAssets.filter { networkIds.contains($0.chain.chainId) }
    }

    static func createItem(for chainAsset: ChainAsset, params: SwapTokenSelectListParams) -> SwapTokenSelectItem {
        let assetList = params.assetList
        let chainAssetId = chainAsset.chainAssetId
        let precision = chainAsset.assetDisplayInfo.assetPrecision

        let balance = (try? assetList.balances[chainAssetId]?.get()).flatMap {
            Decimal.fromSubstrateAmount($0.transferable, precision: precision)
        }

        let priceData = try? assetList.priceResult?.get()[chainAssetId]

        let value: Decimal? = if let balance, let price = priceData.flatMap({ Decimal(string: $0.price) }) {
            balance * price
        } else {
            nil
        }

        return SwapTokenSelectItem(
            chainAsset: chainAsset,
            balance: balance,
            value: value,
            priceData: priceData,
            hasAccount: hasAccount(on: chainAsset.chain, wallet: params.wallet)
        )
    }

    static func compare(
        _ lhs: SwapTokenSelectItem,
        _ rhs: SwapTokenSelectItem,
        rank: [ChainAssetId: Int]
    ) -> Bool {
        let lhsValue = lhs.value ?? 0
        let rhsValue = rhs.value ?? 0

        if lhsValue != rhsValue {
            return lhsValue > rhsValue
        }

        let lhsBalance = lhs.balance ?? 0
        let rhsBalance = rhs.balance ?? 0

        if lhsBalance != rhsBalance {
            return lhsBalance > rhsBalance
        }

        switch (rank[lhs.chainAsset.chainAssetId], rank[rhs.chainAsset.chainAssetId]) {
        case let (lhsRank?, rhsRank?) where lhsRank != rhsRank:
            return lhsRank < rhsRank
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        default:
            break
        }

        let lhsChain = lhs.chainAsset.chain
        let rhsChain = rhs.chainAsset.chain

        if lhsChain.chainId != rhsChain.chainId {
            return ChainModelCompator.defaultComparator(chain1: lhsChain, chain2: rhsChain)
        }

        return lhs.chainAsset.asset.symbol.lexicographicallyPrecedes(rhs.chainAsset.asset.symbol)
    }

    static func hasPendingBalances(in chainAssets: [ChainAsset], assetList: AssetListModel) -> Bool {
        chainAssets.contains { chainAsset in
            let chainAssetId = chainAsset.chainAssetId

            guard assetList.allChains[chainAssetId.chainId]?.asset(for: chainAssetId.assetId) != nil else {
                return false
            }

            return assetList.balanceResults[chainAssetId] == nil
        }
    }

    static func extractNetworks(from chainAssets: [ChainAsset]) -> [ChainModel] {
        let chains = chainAssets.reduce(into: [ChainModel.Id: ChainModel]()) { result, chainAsset in
            result[chainAsset.chain.chainId] = chainAsset.chain
        }

        return Array(chains.values).sortedUsingDefaultComparator()
    }
}

// MARK: Constants

private extension SwapTokenSelectListBuilder {
    enum Constants {
        static let pausedNetworkMarker = "(PAUSED)"
    }
}
