import Foundation
import Operation_iOS

final class TransactionHistoryResolver {
    let storageFacade: StorageFacadeProtocol
    let chainRegistry: ChainRegistryProtocol

    init(storageFacade: StorageFacadeProtocol, chainRegistry: ChainRegistryProtocol) {
        self.storageFacade = storageFacade
        self.chainRegistry = chainRegistry
    }
}

extension TransactionHistoryResolver: TransactionHistoryResolving {
    func createResolutionWrapper(
        for key: TransactionTrackingKey,
        outcome: TransactionTrackingOutcome
    ) -> CompoundOperationWrapper<Void> {
        let filter = NSPredicate.filterTransactionsBy(chainId: key.chainId, transactionHash: key.transactionHash)

        let fetchRepository: CoreDataRepository<TransactionHistoryItem, CDTransactionItem> =
            storageFacade.createRepository(filter: filter, sortDescriptors: [])

        let chain = chainRegistry.getChain(for: key.chainId)
        let saveRepository = storageFacade.createRepository(
            filter: filter,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(TransactionHistoryResolutionMapper(chain: chain))
        )

        let fetchOperation = fetchRepository.fetchAllOperation(with: RepositoryFetchOptions())

        let saveOperation = saveRepository.saveOperation({
            let rows = try fetchOperation.extractNoCancellableResultData()

            return rows.map { TransactionHistoryResolutionMapper.Model(identifier: $0.identifier, outcome: outcome) }
        }, { [] })

        saveOperation.addDependency(fetchOperation)

        return CompoundOperationWrapper(targetOperation: saveOperation, dependencies: [fetchOperation])
    }
}
