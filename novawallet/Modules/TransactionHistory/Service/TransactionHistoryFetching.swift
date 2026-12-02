import Foundation
import Operation_iOS

enum TransactionHistoryFetcherError: Error {
    case remoteFetchFailed(Error)
}

/// Where the changes that a fetcher hands over come from. A fetcher states it for every batch, since the
/// history treats the two differently: only a page of the source tells what the current request has brought.
enum TransactionHistoryChangesOrigin {
    /// Operations kept in the local storage or a change of that storage, whatever caused it
    case storage

    /// A page the fetcher requested from the history source for the current request, the first one or a
    /// next one. The page may be empty.
    case source
}

protocol TransactionHistoryFetcherDelegate: AnyObject {
    func didReceiveHistoryChanges(
        _ fetcher: TransactionHistoryFetching,
        changes: [DataProviderChange<TransactionHistoryItem>],
        origin: TransactionHistoryChangesOrigin
    )

    func didReceiveHistoryError(_ fetcher: TransactionHistoryFetching, error: TransactionHistoryFetcherError)

    func didUpdateFetchingState()
}

protocol TransactionHistoryFetching: AnyObject {
    var delegate: TransactionHistoryFetcherDelegate? { get set }

    var isComplete: Bool { get }

    var isFetching: Bool { get }

    func start()

    func fetchNext()
}
