import Foundation
import Operation_iOS
import Foundation_iOS

/**
 *  Class is designed to handle creation of `ChainRegistryProtocol` instance for application.
 *
 *  Here is list of important config settings applied:
 *  - common and chain types are saved to `Caches` (if unavailable then `tmp` is used)
 *      in `runtime` directory;
 *  - `OperationManagerFacade.runtimeBuildingQueue` queue is used for chain registry
 *      to perform operations faster with `userInitiated` quality of service.
 */

final class ChainRegistryFactory {
    /**
     *  Creates chain registry with on-disk database manager. This function must be used by the application
     *  by default.
     *
     *  - Returns: new instance conforming to `ChainRegistryProtocol`.
     */

    static func createDefaultRegistry() -> ChainRegistryProtocol {
        let repositoryFacade = SubstrateDataStorageFacade.shared
        return createDefaultRegistry(from: repositoryFacade)
    }

    /**
     *  Creates chain registry with provided database manager. This function must be used when
     *  there is a need to override `createDefaultRegistry()` behavior that stores database on disk.
     *  For example, in tests it is more conveinent to use in-memory database.
     *
     *  - Parameters:
     *      - repositoryFacade: Database manager to use for chain registry.
     *
     *  - Returns: new instance conforming to `ChainRegistryProtocol`.
     */
    static func createDefaultRegistry(
        from repositoryFacade: StorageFacadeProtocol
    ) -> ChainRegistryProtocol {
        createRegistryWithRouting(from: repositoryFacade).registry
    }

    // swiftlint:disable:next function_body_length
    static func createRegistryWithRouting(
        from repositoryFacade: StorageFacadeProtocol
    ) -> (registry: ChainRegistryProtocol, routing: EvmRpcProxyRouting) {
        let runtimeMetadataRepository: CoreDataRepository<RuntimeMetadataItem, CDRuntimeMetadataItem> =
            repositoryFacade.createRepository()

        let dataFetchOperationFactory = DataOperationFactory()

        let filesOperationFactory = createFilesOperationFactory()

        let runtimeSyncService = RuntimeSyncService(
            repository: AnyDataProviderRepository(runtimeMetadataRepository),
            runtimeFetchFactory: RuntimeFetchOperationFactory(operationQueue: OperationManagerFacade.runtimeSyncQueue),
            runtimeLocalMigrator: RuntimeLocalMigrator.createLatest(),
            filesOperationFactory: filesOperationFactory,
            dataOperationFactory: dataFetchOperationFactory,
            eventCenter: EventCenter.shared,
            operationQueue: OperationManagerFacade.runtimeSyncQueue,
            logger: Logger.shared
        )

        let runtimeProviderFactory = RuntimeProviderFactory(
            fileOperationFactory: filesOperationFactory,
            repository: AnyDataProviderRepository(runtimeMetadataRepository),
            dataOperationFactory: dataFetchOperationFactory,
            eventCenter: EventCenter.shared,
            operationQueue: OperationManagerFacade.runtimeBuildingQueue,
            logger: Logger.shared
        )

        let runtimeProviderPool = RuntimeProviderPool(runtimeProviderFactory: runtimeProviderFactory)

        let applicationHandlingProxy = SecurityLayerService.shared.applicationHandlingProxy
        let routing = EvmRpcProxyRouting(
            authProvider: NovaAuthFacade.shared,
            applicationHandler: applicationHandlingProxy.addApplicationHandler(),
            operationQueue: OperationManagerFacade.sharedDefaultQueue,
            logger: Logger.shared
        )

        let connectionPool = ConnectionPool(
            connectionFactory: ConnectionFactory(
                logger: Logger.shared,
                operationQueue: OperationManagerFacade.assetsSyncQueue,
                proxyRouting: routing
            ),
            applicationHandler: applicationHandlingProxy.addApplicationHandler()
        )

        routing.delegate = connectionPool
        routing.setup()

        let mapper = ChainModelMapper()
        let chainRepository: CoreDataRepository<ChainModel, CDChain> =
            repositoryFacade.createRepository(mapper: AnyCoreDataMapper(mapper))

        let chainProvider = createChainProvider(from: repositoryFacade, chainRepository: chainRepository)

        let chainSyncService = ChainSyncService(
            url: ApplicationConfig.shared.chainListURL,
            evmAssetsURL: ApplicationConfig.shared.evmAssetsURL,
            chainConverter: ChainModelConverter(),
            dataFetchFactory: dataFetchOperationFactory,
            repository: AnyDataProviderRepository(chainRepository),
            eventCenter: EventCenter.shared,
            operationQueue: OperationManagerFacade.runtimeSyncQueue,
            logger: Logger.shared
        )

        let specVersionSubscriptionFactory = SpecVersionSubscriptionFactory(
            runtimeSyncService: runtimeSyncService,
            logger: Logger.shared
        )

        let commonTypesSyncService = CommonTypesSyncService(
            url: ApplicationConfig.shared.commonTypesURL,
            filesOperationFactory: filesOperationFactory,
            dataOperationFactory: dataFetchOperationFactory,
            eventCenter: EventCenter.shared,
            operationQueue: OperationManagerFacade.runtimeSyncQueue
        )

        let registry = ChainRegistry(
            runtimeProviderPool: runtimeProviderPool,
            connectionPool: connectionPool,
            chainSyncService: chainSyncService,
            runtimeSyncService: runtimeSyncService,
            commonTypesSyncService: commonTypesSyncService,
            chainProvider: chainProvider,
            specVersionSubscriptionFactory: specVersionSubscriptionFactory,
            logger: Logger.shared
        )

        return (registry, routing)
    }

    private static func createFilesOperationFactory() -> RuntimeFilesOperationFactoryProtocol {
        let topDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ??
            FileManager.default.temporaryDirectory
        let runtimeDirectory = topDirectory.appendingPathComponent("runtime").path
        return RuntimeFilesOperationFactory(
            repository: FileRepository(),
            directoryPath: runtimeDirectory
        )
    }

    private static func createChainProvider(
        from repositoryFacade: StorageFacadeProtocol,
        chainRepository: CoreDataRepository<ChainModel, CDChain>
    ) -> StreamableProvider<ChainModel> {
        let chainObserver = CoreDataContextObservable(
            service: repositoryFacade.databaseService,
            mapper: chainRepository.dataMapper,
            predicate: { _ in true }
        )

        chainObserver.start { error in
            if let error = error {
                Logger.shared.error("Chain database observer unexpectedly failed: \(error)")
            }
        }

        return StreamableProvider(
            source: AnyStreamableSource(EmptyStreamableSource<ChainModel>()),
            repository: AnyDataProviderRepository(chainRepository),
            observable: AnyDataProviderRepositoryObservable(chainObserver),
            operationManager: OperationManagerFacade.sharedManager
        )
    }
}
