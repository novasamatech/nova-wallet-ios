import Foundation
import Operation_iOS

/// Which operations an open history has handed over to its list. When the history is requested again from
/// the first page, the operations that neither the new request nor the local storage bring back have to
/// leave the list: they came with the pages of the previous request.
struct TransactionHistoryShownOperations {
    private var shown: Set<String> = []
    private var fromPreviousRequest: Set<String>?

    mutating func apply(changes: [DataProviderChange<TransactionHistoryItem>]) {
        changes.forEach { change in
            switch change {
            case let .insert(item), let .update(item):
                shown.insert(item.identifier)
                fromPreviousRequest?.remove(item.identifier)
            case let .delete(identifier):
                shown.remove(identifier)
                fromPreviousRequest?.remove(identifier)
            }
        }
    }

    /// The history is requested again while the list keeps what it has
    mutating func startNewRequest() {
        fromPreviousRequest = (fromPreviousRequest ?? []).union(shown)
        shown = []
    }

    /// The first page of the new request is in the list: returns what is left from the previous request
    mutating func finishNewRequest() -> [String] {
        let leftovers = fromPreviousRequest ?? []
        fromPreviousRequest = nil

        return Array(leftovers)
    }

    /// The list has been emptied
    mutating func reset() {
        shown = []
        fromPreviousRequest = nil
    }
}
