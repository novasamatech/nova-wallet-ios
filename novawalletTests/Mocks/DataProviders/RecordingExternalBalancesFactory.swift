import Foundation
@testable import novawallet
import Operation_iOS

/// Keeps for which tokens an external balance provider was asked, in the order of the requests, and gives none
final class RecordingExternalBalancesFactory: ExternalBalanceLocalSubscriptionFactoryProtocol {
    private(set) var requestedChainAssets: [ChainAsset] = []

    var requested: [ChainAssetId] { requestedChainAssets.map(\.chainAssetId) }

    func getExternalAssetBalanceProvider(
        for _: AccountId,
        chainAsset: ChainAsset
    ) -> StreamableProvider<ExternalAssetBalance>? {
        requestedChainAssets.append(chainAsset)

        return nil
    }

    func getAllExternalAssetBalanceProvider() -> StreamableProvider<ExternalAssetBalance>? { nil }
}
