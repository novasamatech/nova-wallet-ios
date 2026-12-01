import Foundation

// A provider owns these services and has to stop them with throttle(): it takes the service's own lock,
// while stopSyncUp() called from outside races with the callbacks of a sync in progress
typealias ExternalBalanceSyncServiceProtocol = SyncServiceProtocol & ApplicationServiceProtocol

protocol ExternalAssetBalanceServiceFactoryProtocol {
    func createAutomaticSyncServices(
        for chainAsset: ChainAsset,
        accountId: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol]

    func createPollingSyncServices(
        for chainAsset: ChainAsset,
        accountId: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol]
}
