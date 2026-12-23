import Foundation
import Operation_iOS

protocol AHMInfoRepositoryProtocol {
    func fetch(by chainId: ChainModel.Id) -> CompoundOperationWrapper<AHMRemoteData?>
}

final class AHMInfoRepository {
    private let cache: ExpiringInMemoryCache<ChainModel.Id, AHMRemoteData>
    private let fetchOperationFactory: AHMInfoFetchOperationFactoryProtocol
    private let ahmConfigsPath: String

    private let mutex = NSLock()

    init(
        cache: ExpiringInMemoryCache<ChainModel.Id, AHMRemoteData> = .init(expirationPeriod: .day),
        fetchOperationFactory: AHMInfoFetchOperationFactoryProtocol = AHMInfoFetchOperationFactory(),
        ahmConfigsPath: String = ApplicationConfig.shared.assetHubMigrationConfigsPath
    ) {
        self.cache = cache
        self.fetchOperationFactory = fetchOperationFactory
        self.ahmConfigsPath = ahmConfigsPath
    }
}

// MARK: - Private

private extension AHMInfoRepository {
    func fetchCachedConfigs() -> [AHMRemoteData] {
        mutex.lock()
        defer { mutex.unlock() }

        return cache.fetchAllValues()
    }

    func createFetchWrapper(by chainId: ChainModel.Id) -> CompoundOperationWrapper<AHMRemoteData?> {
        let fetchAllWrapper = createFetchAllWrapper()

        let mapOperation: BaseOperation<AHMRemoteData?> = ClosureOperation {
            let ahmConfigs = try fetchAllWrapper.targetOperation.extractNoCancellableResultData()

            return ahmConfigs.first { $0.sourceData.chainId == chainId }
        }

        mapOperation.addDependency(fetchAllWrapper.targetOperation)

        return fetchAllWrapper.insertingTail(operation: mapOperation)
    }

    func createFetchAllWrapper() -> CompoundOperationWrapper<[AHMRemoteData]> {
        let fetchWrapper = fetchOperationFactory.createWrapper()
        let cacheUpdateOperation = createCacheUpdateOperation(dependingOn: fetchWrapper.targetOperation)

        cacheUpdateOperation.addDependency(fetchWrapper.targetOperation)

        return fetchWrapper.insertingTail(operation: cacheUpdateOperation)
    }

    func createCacheUpdateOperation(
        dependingOn fetchOperation: BaseOperation<[AHMRemoteData]>
    ) -> BaseOperation<[AHMRemoteData]> {
        ClosureOperation { [weak self] in
            let ahmConfigs = try fetchOperation.extractNoCancellableResultData()

            self?.mutex.lock()

            ahmConfigs.forEach {
                self?.cache.store(
                    value: $0,
                    for: $0.sourceData.chainId
                )
            }

            self?.mutex.unlock()

            return ahmConfigs
        }
    }
}

// MARK: - AHMInfoRepositoryProtocol

extension AHMInfoRepository: AHMInfoRepositoryProtocol {
    func fetch(by chainId: ChainModel.Id) -> CompoundOperationWrapper<AHMRemoteData?> {
        // The config lists only the migrated chains, so a filled cache also answers for all the others
        let cachedConfigs = fetchCachedConfigs()

        guard cachedConfigs.isEmpty else {
            return .createWithResult(cachedConfigs.first { $0.sourceData.chainId == chainId })
        }

        return createFetchWrapper(by: chainId)
    }
}

// MARK: - Shared

extension AHMInfoRepository {
    static let shared = AHMInfoRepository()
}
