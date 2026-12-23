import Foundation
import Operation_iOS

protocol TransactionLocalStorageSubscriber: AnyObject {
    var transactionLocalSubscriptionFactory: TransactionLocalSubscriptionFactoryProtocol { get }

    var transactionLocalSubscriptionHandler: TransactionLocalSubscriptionHandler { get }

    func subscribeToTransaction(
        for txId: String,
        chainId: ChainModel.Id
    ) -> TransactionLocalSubscription
}

extension TransactionLocalStorageSubscriber {
    func subscribeToTransaction(
        for txId: String,
        chainId: ChainModel.Id
    ) -> TransactionLocalSubscription {
        transactionLocalSubscriptionFactory.createTransactionSubscription(
            for: txId,
            chainId: chainId,
            handler: transactionLocalSubscriptionHandler
        )
    }
}

extension TransactionLocalStorageSubscriber where Self: TransactionLocalSubscriptionHandler {
    var transactionLocalSubscriptionHandler: TransactionLocalSubscriptionHandler { self }
}

final class TransactionLocalSubscription {
    private let observable: CoreDataContextObservable<TransactionHistoryItem, CDTransactionItem>
    private let snapshotStore = CancellableCallStore()
    private weak var handler: TransactionLocalSubscriptionHandler?

    init(
        observable: CoreDataContextObservable<TransactionHistoryItem, CDTransactionItem>,
        snapshot: BaseOperation<[TransactionHistoryItem]>,
        operationQueue: OperationQueue,
        handler: TransactionLocalSubscriptionHandler
    ) {
        self.observable = observable
        self.handler = handler

        // Register before reading. Both callbacks run on main, and a save carries the entire row,
        // so we can discard the snapshot even if its completion is already queued.
        observable.addObserver(self, deliverOn: .main) { [weak self] changes in
            self?.snapshotStore.clear()
            self?.handler?.handleTransactions(result: .success(changes))
        }

        observable.start { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    self?.handler?.handleTransactions(result: .failure(error))
                } else {
                    self?.fetchSnapshot(snapshot, in: operationQueue)
                }
            }
        }
    }
}

private extension TransactionLocalSubscription {
    func fetchSnapshot(_ snapshot: BaseOperation<[TransactionHistoryItem]>, in queue: OperationQueue) {
        execute(
            operation: snapshot,
            inOperationQueue: queue,
            backingCallIn: snapshotStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            let changes = result.map { items in
                items.map { DataProviderChange.insert(newItem: $0) }
            }
            self?.handler?.handleTransactions(result: changes)
        }
    }
}
