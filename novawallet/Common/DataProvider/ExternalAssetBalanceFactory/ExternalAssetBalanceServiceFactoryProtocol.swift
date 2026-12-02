import Foundation

// A balance provider owns these services: it starts them with setup() and stops them with throttle(), which
// takes the service's own lock (stopSyncUp() called from outside races with the callbacks of a sync).
//
// What a service owes in return: throttle() of BaseSyncService calls stopSyncUp() only while a sync is in
// progress, so a service whose subscriptions stay alive after a completed sync must release them in
// deactivate() as well. A service that does not keeps its subscription on the node for good.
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
