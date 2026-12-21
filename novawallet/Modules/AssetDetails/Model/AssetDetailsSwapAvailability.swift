import Foundation

enum AssetDetailsSwapAvailability {
    case unavailable
    case regionRefused
    case pay
    case receive

    var allowsSwap: Bool {
        switch self {
        case .pay, .receive:
            true
        case .unavailable, .regionRefused:
            false
        }
    }
}

extension AssetDetailsSwapAvailability {
    static func isExchangerListed(_ chainAsset: ChainAsset, in catalogue: ExchangerAssetList?) -> Bool {
        let chains = [chainAsset.chain.chainId: chainAsset.chain]

        return catalogue.map {
            ExchangerCatalogueGate().admittedAssets(in: $0, chains: chains)[chainAsset.chainAssetId] != nil
        } ?? false
    }
}
