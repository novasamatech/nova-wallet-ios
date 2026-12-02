import Foundation
import Operation_iOS

/// Gets the first page of the source and what has been stored for it
typealias TransactionSyncResultClosure = (WalletRemoteHistoryData, TransactionHistoryMergeResult) -> Void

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
        let saveOperation = repository.saveOperation({
            try mergeOperation.extractNoCancellableResultData().historyItems
        }, {
            try mergeOperation.extractNoCancellableResultData().identifiersToDelete
        })

        return AsyncClosureOperation { [weak self] completion in
            guard let self else {
                throw BaseOperationError.parentOperationCancelled
            }

            try submitUnlessStopped(saveOperation, completion: completion)
        }
    }

    // A sync that was stopped must not write: the history may have been requested again by then, and a late
    // write would put a first page of the previous kind over the one of the new request. Cancelling is not
    // enough for that, since it does not reach a save that has already started. So the write is handed to
    // the storage under the lock that stopping takes: once `throttle()` has returned, it is either queued
    // in the storage, which works in the order it is asked, ahead of whatever the next request does there,
    // or it never happens.
    private func submitUnlessStopped(
        _ saveOperation: BaseOperation<Void>,
        completion: @escaping (Result<Void, Error>) -> Void
    ) throws {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard isActive else {
            throw BaseOperationError.parentOperationCancelled
        }

        saveOperation.completionBlock = {
            do {
                try saveOperation.extractNoCancellableResultData()
                completion(.success(()))
            } catch {
                completion(.failure(error))
            }
        }

        // runs up to the point where the storage has got the write, the rest goes on in the storage
        saveOperation.start()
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
            guard self?.cancellable === wrapper else {
                return
            }

            self?.cancellable = nil

            do {
                // check that flow completed successfully
                try saveOperation.extractNoCancellableResultData()

                let remoteData = try remoteFetchWrapper.targetOperation.extractNoCancellableResultData()
                let mergeResult = try mergeOperation.extractNoCancellableResultData()

                self?.complete(nil)
                self?.completionClosure(remoteData, mergeResult)

            } catch {
                self?.complete(error)
            }
        }

        cancellable = wrapper

        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    override func stopSyncUp() {
        clear(cancellable: &cancellable)
    }
}
