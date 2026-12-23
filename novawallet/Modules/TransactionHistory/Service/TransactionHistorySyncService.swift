import Foundation
import Operation_iOS

typealias TransactionSyncResultClosure = (Result<WalletRemoteHistoryData, Error>) -> Void

final class TransactionHistorySyncService: BaseSyncService, AnyCancellableCleaning {
    let remoteOperationFactory: WalletRemoteHistoryFactoryProtocol
    let repository: AnyDataProviderRepository<TransactionHistoryItem>
    let accountId: AccountId
    let chainAsset: ChainAsset
    let pageSize: Int
    let operationQueue: OperationQueue
    let completionClosure: TransactionSyncResultClosure

    @Atomic(defaultValue: nil) private var cancellable: CancellableCall?

    init(
        chainAsset: ChainAsset,
        accountId: AccountId,
        remoteOperationFactory: WalletRemoteHistoryFactoryProtocol,
        repository: AnyDataProviderRepository<TransactionHistoryItem>,
        pageSize: Int,
        operationQueue: OperationQueue,
        completionClosure: @escaping TransactionSyncResultClosure
    ) {
        self.remoteOperationFactory = remoteOperationFactory
        self.accountId = accountId
        self.chainAsset = chainAsset
        self.repository = repository
        self.pageSize = pageSize
        self.operationQueue = operationQueue
        self.completionClosure = completionClosure
    }

    private func createLocalSaveWrapper(
        depending mergeOperation: BaseOperation<TransactionHistoryMergeResult>
    ) -> BaseOperation<Void> {
        repository.saveOperation({
            try mergeOperation.extractNoCancellableResultData().historyItems
        }, {
            let result = try mergeOperation.extractNoCancellableResultData()

            /**
             *  We delete local items that appeared remotely but as we also save remote items then
             *  no need to remove them locally.
             */
            let savedItemsDict = result.historyItems.reduceToDict()
            return result.identifiersToRemove.filter { savedItemsDict[$0] == nil }
        })
    }

    private func createHistoryMergeOperation(
        dependingOn remoteOperation: BaseOperation<WalletRemoteHistoryData>,
        localOperation: BaseOperation<[TransactionHistoryItem]>,
        chainAsset: ChainAsset
    ) -> BaseOperation<TransactionHistoryMergeResult> {
        ClosureOperation {
            let remoteTransactions = try remoteOperation.extractNoCancellableResultData().historyItems
            let localTransactions = try localOperation.extractNoCancellableResultData()

            let mergeResult: TransactionHistoryMergeResult

            if !localTransactions.isEmpty {
                let manager = TransactionHistoryMergeManager(chainAsset: chainAsset)

                mergeResult = manager.merge(remoteItems: remoteTransactions, localItems: localTransactions)
            } else {
                let transactions: [TransactionHistoryItem] = remoteTransactions.compactMap { item in
                    item.createTransaction(chainAsset: chainAsset)
                }

                mergeResult = TransactionHistoryMergeResult(
                    historyItems: transactions,
                    identifiersToRemove: []
                )
            }

            return mergeResult
        }
    }

    private func createRemoteOperationWrapper() -> CompoundOperationWrapper<WalletRemoteHistoryData> {
        let pagination = Pagination(count: pageSize, context: nil)

        return remoteOperationFactory.createOperationWrapper(
            for: accountId,
            pagination: pagination
        )
    }

    override func performSyncUp() {
        let remoteFetchWrapper = createRemoteOperationWrapper()
        let localFetchOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())

        localFetchOperation.addDependency(remoteFetchWrapper.targetOperation)

        let mergeOperation = createHistoryMergeOperation(
            dependingOn: remoteFetchWrapper.targetOperation,
            localOperation: localFetchOperation,
            chainAsset: chainAsset
        )

        mergeOperation.addDependency(localFetchOperation)

        let saveOperation = createLocalSaveWrapper(depending: mergeOperation)

        saveOperation.addDependency(mergeOperation)

        let wrapper = CompoundOperationWrapper(
            targetOperation: saveOperation,
            dependencies: remoteFetchWrapper.allOperations + [localFetchOperation, mergeOperation]
        )

        saveOperation.completionBlock = { [weak self] in
            let result = Result {
                try saveOperation.extractNoCancellableResultData()
                return try remoteFetchWrapper.targetOperation.extractNoCancellableResultData()
            }

            DispatchQueue.main.async {
                self?.handleSyncResult(result, for: wrapper)
            }
        }

        cancellable = wrapper

        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    override func stopSyncUp() {
        clear(cancellable: &cancellable)
    }
}

private extension TransactionHistorySyncService {
    func handleSyncResult(_ result: Result<WalletRemoteHistoryData, Error>, for wrapper: CancellableCall) {
        guard cancellable === wrapper else {
            return
        }

        cancellable = nil

        switch result {
        case .success:
            complete(nil)
        case let .failure(error):
            complete(error)

            guard
                (error as? BaseOperationError) != .parentOperationCancelled,
                (error as? DataProviderError) != .dependencyCancelled,
                !NetworkOperationHelper.isCancellation(error: error)
            else {
                return
            }
        }

        completionClosure(result)
    }
}
