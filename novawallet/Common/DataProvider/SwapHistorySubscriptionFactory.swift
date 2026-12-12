import Foundation
import Operation_iOS

protocol SwapHistorySubscriptionFactoryProtocol {
    func getRecordsProvider(for metaId: MetaAccountModel.Id) -> StreamableProvider<SwapHistoryRecord>
}

final class SwapHistorySubscriptionFactory: BaseLocalSubscriptionFactory {
    static let shared = SwapHistorySubscriptionFactory(
        storageFacade: UserDataStorageFacade.shared,
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        logger: Logger.shared
    )

    let storageFacade: StorageFacadeProtocol
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    init(storageFacade: StorageFacadeProtocol, operationQueue: OperationQueue, logger: LoggerProtocol) {
        self.storageFacade = storageFacade
        self.operationQueue = operationQueue
        self.logger = logger
    }
}

extension SwapHistorySubscriptionFactory: SwapHistorySubscriptionFactoryProtocol {
    func getRecordsProvider(for metaId: MetaAccountModel.Id) -> StreamableProvider<SwapHistoryRecord> {
        clearIfNeeded()

        let cacheKey = "records-\(metaId)"

        if let provider = getProvider(for: cacheKey) as? StreamableProvider<SwapHistoryRecord> {
            return provider
        }

        let mapper = AnyCoreDataMapper(SwapHistoryRecordMapper())
        let repository = storageFacade.createRepository(
            filter: .swapHistoryRecords(for: metaId),
            sortDescriptors: [],
            mapper: mapper
        )

        let observable = CoreDataContextObservable(
            service: storageFacade.databaseService,
            mapper: mapper,
            predicate: { $0.metaId == metaId }
        )

        observable.start { [weak self] error in
            if let error {
                self?.logger.error("Swap history observable failed: \(error)")
            }
        }

        let provider = StreamableProvider(
            source: AnyStreamableSource(EmptyStreamableSource<SwapHistoryRecord>()),
            repository: AnyDataProviderRepository(repository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: OperationManager(operationQueue: operationQueue)
        )

        saveProvider(provider, for: cacheKey)

        return provider
    }
}
