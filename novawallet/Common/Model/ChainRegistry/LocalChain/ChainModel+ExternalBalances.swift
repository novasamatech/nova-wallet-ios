import Foundation

/// What is synced on top of the on-chain balance of a token. It is the single answer to "which external
/// balances does this token have now": the list of tracked tokens, the sync services of a balance provider
/// and the identity of that provider are all derived from it, so a change of it renews the provider.
struct ExternalBalanceSources: OptionSet, Hashable {
    let rawValue: UInt8

    static let nominationPools = ExternalBalanceSources(rawValue: 1 << 0)
    static let crowdloans = ExternalBalanceSources(rawValue: 1 << 1)
    static let subtensorStaking = ExternalBalanceSources(rawValue: 1 << 2)
}

extension ChainModel {
    // Whether a chain has nomination pools is known only from its runtime, so the staking config is not
    // read here: the native token of any chain with a synced runtime qualifies and the pallet itself
    // is checked where the runtime is at hand. A light sync chain is left out because asking the
    // registry for its runtime switches it to full sync.
    func canHaveNominationPools(for asset: AssetModel) -> Bool {
        asset.isUtility && hasSubstrateRuntime && isFullSyncMode
    }

    func externalBalanceSources(for asset: AssetModel) -> ExternalBalanceSources {
        var sources: ExternalBalanceSources = []

        if canHaveNominationPools(for: asset) {
            sources.insert(.nominationPools)
        }

        if asset.isUtility, hasCrowdloans {
            sources.insert(.crowdloans)
        }

        if asset.hasSubtensorStaking {
            sources.insert(.subtensorStaking)
        }

        return sources
    }

    func chainAssetsWithExternalBalances() -> [ChainAsset] {
        assets.compactMap { asset in
            guard !externalBalanceSources(for: asset).isEmpty else {
                return nil
            }

            return ChainAsset(chain: self, asset: asset)
        }
    }
}
