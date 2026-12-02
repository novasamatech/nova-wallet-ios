import Foundation
import Operation_iOS

final class NominationPoolExternalServiceFactory {
    let storageFacade: StorageFacadeProtocol
    let chainRegistry: ChainRegistryProtocol
    let eventCenter: EventCenterProtocol
    let operationQueue: OperationQueue
    let workingQueue: DispatchQueue
    let logger: LoggerProtocol

    init(
        storageFacade: StorageFacadeProtocol,
        chainRegistry: ChainRegistryProtocol,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue,
        workingQueue: DispatchQueue,
        logger: LoggerProtocol
    ) {
        self.storageFacade = storageFacade
        self.chainRegistry = chainRegistry
        self.eventCenter = eventCenter
        self.operationQueue = operationQueue
        self.workingQueue = workingQueue
        self.logger = logger
    }
}

extension NominationPoolExternalServiceFactory: ExternalAssetBalanceServiceFactoryProtocol {
    func createAutomaticSyncServices(
        for chainAsset: ChainAsset,
        accountId: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol] {
        guard chainAsset.externalBalanceSources.contains(.nominationPools) else {
            return []
        }

        // the connection and the runtime are resolved by the service on every attempt:
        // when they are missing now the sync is repeated instead of being dropped for good
        let runtimeConnectionStore = ChainRegistryRuntimeConnectionStore(
            chainId: chainAsset.chain.chainId,
            chainRegistry: chainRegistry
        )

        let mapper = PooledAssetBalanceMapper()

        let repository = storageFacade.createRepository(mapper: AnyCoreDataMapper(mapper))

        let service = PooledBalanceUpdatingService(
            accountId: accountId,
            chainAsset: chainAsset,
            repository: AnyDataProviderRepository(repository),
            runtimeConnectionStore: runtimeConnectionStore,
            eventCenter: eventCenter,
            operationQueue: operationQueue,
            workingQueue: workingQueue,
            logger: logger
        )

        return [service]
    }

    func createPollingSyncServices(
        for _: ChainAsset,
        accountId _: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol] {
        []
    }
}
