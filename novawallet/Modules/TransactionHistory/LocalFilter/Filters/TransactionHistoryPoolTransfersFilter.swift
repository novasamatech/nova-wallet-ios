import Foundation

/// Hides the transfers of a pool's own accounts while the mode of the history says so. When that is, is the
/// rule of `PoolOperationsHistoryMode`; this filter only knows which accounts belong to pools. The mode is
/// asked on every check, so the filter follows it at once.
final class TransactionHistoryPoolTransfersFilter {
    let poolAccountsFilter: TransactionHistoryLocalFilterProtocol
    let poolOperationsMode: PoolOperationsHistoryModeProtocol

    init(
        poolAccountsFilter: TransactionHistoryLocalFilterProtocol,
        poolOperationsMode: PoolOperationsHistoryModeProtocol
    ) {
        self.poolAccountsFilter = poolAccountsFilter
        self.poolOperationsMode = poolOperationsMode
    }
}

extension TransactionHistoryPoolTransfersFilter: TransactionHistoryLocalFilterProtocol {
    func shouldDisplayOperation(model: TransactionHistoryItem) -> Bool {
        guard poolOperationsMode.hidesPoolTransfers else {
            return true
        }

        return poolAccountsFilter.shouldDisplayOperation(model: model)
    }
}
