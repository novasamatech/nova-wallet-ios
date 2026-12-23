import Foundation
import Operation_iOS

final class TransactionHistoryLocalFetcher {
    let provider: StreamableProvider<TransactionHistoryItem>

    weak var delegate: TransactionHistoryFetcherDelegate?
    private(set) var isFetching = false

    init(provider: StreamableProvider<TransactionHistoryItem>) {
        self.provider = provider
    }
}

extension TransactionHistoryLocalFetcher: TransactionHistoryFetching {
    var isComplete: Bool {
        true
    }

    func start() {
        isFetching = true
        provider.removeObserver(self)

        let updateClosure: ([DataProviderChange<TransactionHistoryItem>]) -> Void = { [weak self] changes in
            guard let strongSelf = self else {
                return
            }

            strongSelf.delegate?.didReceiveHistoryChanges(strongSelf, changes: changes)

            if strongSelf.isFetching {
                strongSelf.isFetching = false
                strongSelf.delegate?.didUpdateFetchingState()
            }
        }

        let failureClosure: (Error) -> Void = { [weak self] error in
            guard let strongSelf = self else {
                return
            }

            strongSelf.isFetching = false
            strongSelf.delegate?.didReceiveHistoryError(strongSelf, error: .remoteFetchFailed(error))
        }

        let options = StreamableProviderObserverOptions(
            alwaysNotifyOnRefresh: false,
            waitsInProgressSyncOnAdd: false,
            initialSize: 0,
            refreshWhenEmpty: false
        )

        provider.addObserver(
            self,
            deliverOn: .main,
            executing: updateClosure,
            failing: failureClosure,
            options: options
        )
    }

    func fetchNext() {}
}
