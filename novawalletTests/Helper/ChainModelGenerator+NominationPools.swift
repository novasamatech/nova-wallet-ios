import Foundation
@testable import novawallet

extension ChainModelGenerator {
    static let poolsSubqueryHistoryUrl = URL(string: "https://history.test/graphql")!

    /// A chain with the native token and one more token. Its staking config is whatever the test passes, since the
    /// pool stake and the pool history must not depend on it.
    static func generatePoolsChain(
        chainId: ChainModel.Id? = nil,
        nativeStakings: [StakingType]? = nil,
        secondaryStakings: [StakingType]? = nil,
        syncMode: ChainSyncMode = .full,
        hasSubstrateRuntime: Bool = true,
        hasCrowdloans: Bool = false,
        hasHistorySource: Bool = true
    ) -> ChainModel {
        let assets = [
            generatePoolsAsset(AssetModel.utilityAssetId, stakings: nativeStakings),
            generatePoolsAsset(AssetModel.utilityAssetId + 1, stakings: secondaryStakings)
        ]

        let template = generateChain(
            assets: assets,
            defaultChainId: chainId,
            addressPrefix: 42,
            hasCrowdloans: hasCrowdloans,
            hasSubstrateRuntime: hasSubstrateRuntime
        )

        let historyApi = LocalChainExternalApi(
            apiType: LocalChainApiExternalType.history.rawValue,
            serviceType: AssetHistoryServiceType.subquery.rawValue,
            url: poolsSubqueryHistoryUrl,
            parameters: nil
        )

        return ChainModel(
            chainId: template.chainId,
            parentId: template.parentId,
            name: template.name,
            assets: template.assets,
            nodes: template.nodes,
            nodeSwitchStrategy: template.nodeSwitchStrategy,
            addressPrefix: template.addressPrefix,
            legacyAddressPrefix: template.legacyAddressPrefix,
            types: template.types,
            icon: template.icon,
            options: template.options,
            externalApis: hasHistorySource ? LocalChainExternalApiSet(localApis: [historyApi]) : nil,
            explorers: template.explorers,
            order: template.order,
            additional: template.additional,
            syncMode: syncMode,
            source: template.source,
            connectionMode: template.connectionMode
        )
    }

    private static func generatePoolsAsset(_ assetId: AssetModel.Id, stakings: [StakingType]?) -> AssetModel {
        AssetModel(
            assetId: assetId,
            icon: nil,
            name: UUID().uuidString,
            symbol: String(UUID().uuidString.prefix(3)),
            precision: 12,
            priceId: nil,
            stakings: stakings,
            type: nil,
            typeExtras: nil,
            buyProviders: nil,
            sellProviders: nil,
            source: .remote
        )
    }
}

extension ChainModel {
    var nativePoolsChainAsset: ChainAsset {
        ChainAsset(chain: self, asset: assets.first { $0.isUtility }!)
    }

    var secondaryPoolsChainAsset: ChainAsset {
        ChainAsset(chain: self, asset: assets.first { !$0.isUtility }!)
    }
}
