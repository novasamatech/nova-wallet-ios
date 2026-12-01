import Foundation
import Operation_iOS

final class TransactionHistoryHybridFetcher {
    let remoteOperationFactory: WalletRemoteHistoryFactoryProtocol
    let repository: AnyDataProviderRepository<TransactionHistoryItem>
    let accountId: AccountId
    let chainAsset: ChainAsset
    let pageSize: Int
    let operationQueue: OperationQueue

    private let localFetcher: TransactionHistoryFetching

    @Atomic(defaultValue: nil) private var remoteFetcher: TransactionHistoryFetching?
    @Atomic(defaultValue: nil) private var syncService: TransactionHistorySyncService?

    init(
        accountId: AccountId,
        chainAsset: ChainAsset,
        remoteOperationFactory: WalletRemoteHistoryFactoryProtocol,
        repository: AnyDataProviderRepository<TransactionHistoryItem>,
        provider: StreamableProvider<TransactionHistoryItem>,
        operationQueue: OperationQueue,
        pageSize: Int
    ) {
        self.accountId = accountId
        self.chainAsset = chainAsset
        self.remoteOperationFactory = remoteOperationFactory
        self.repository = repository
        localFetcher = TransactionHistoryLocalFetcher(provider: provider)
        self.operationQueue = operationQueue
        self.pageSize = pageSize
    }

    // A fetch that is replaced must not finish later and overwrite what the next one stored
    deinit {
        syncService?.throttle()
    }

    private func createRemoteFetcher(from result: WalletRemoteHistoryData) {
        remoteFetcher = TransactionHistoryRemoteFetcher(
            accountId: accountId,
            chainAsset: chainAsset,
            operationFactory: remoteOperationFactory,
            operationQueue: operationQueue,
            pageSize: pageSize,
            initPagination: .init(count: pageSize, context: result.context)
        )

        remoteFetcher?.delegate = localFetcher.delegate
    }

    // What the first page changed in the storage reaches the delegate through the local fetcher too, but at
    // a moment nobody can tell. Handing the same changes over here, with this fetcher as their source, says
    // when the answer of the network is on the screen. Applying them twice changes nothing.
    private func notifyFirstPage(storedAs mergeResult: TransactionHistoryMergeResult) {
        let storedIdentifiers = Set(mergeResult.historyItems.map(\.identifier))

        let removals = mergeResult.identifiersToRemove
            .filter { !storedIdentifiers.contains($0) }
            .map { DataProviderChange<TransactionHistoryItem>.delete(deletedIdentifier: $0) }

        let updates = mergeResult.historyItems.map { DataProviderChange.insert(newItem: $0) }

        delegate?.didReceiveHistoryChanges(self, changes: removals + updates)
    }
}

extension TransactionHistoryHybridFetcher: TransactionHistoryFetching {
    var delegate: TransactionHistoryFetcherDelegate? {
        get {
            localFetcher.delegate
        }

        set {
            localFetcher.delegate = newValue
            remoteFetcher?.delegate = newValue
        }
    }

    var isComplete: Bool {
        remoteFetcher?.isComplete ?? false
    }

    var isFetching: Bool {
        remoteFetcher?.isFetching ?? syncService?.isSyncing ?? false
    }

    func start() {
        guard remoteFetcher == nil, syncService == nil else {
            return
        }

        localFetcher.start()

        syncService = TransactionHistorySyncService(
            chainAsset: chainAsset,
            accountId: accountId,
            remoteOperationFactory: remoteOperationFactory,
            repository: repository,
            pageSize: pageSize,
            operationQueue: operationQueue
        ) { [weak self] result, mergeResult in
            self?.syncService = nil
            self?.createRemoteFetcher(from: result)
            DispatchQueue.main.async {
                self?.notifyFirstPage(storedAs: mergeResult)
                self?.delegate?.didUpdateFetchingState()
            }
        }

        syncService?.setup()
    }

    func fetchNext() {
        remoteFetcher?.fetchNext()
    }
}
