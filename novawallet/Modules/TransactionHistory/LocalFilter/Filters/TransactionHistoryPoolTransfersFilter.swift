import Foundation

/// Hides the transfers of a pool's own accounts, but only while the history on the screen was requested with
/// pool operations: there a payout is listed as a reward. In any other history the transfer is the only
/// record of the payout and stays. The mode is asked on every check, so the filter follows it at once.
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
