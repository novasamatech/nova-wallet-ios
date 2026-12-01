import Foundation

protocol PoolOperationsHistoryModeProtocol: AnyObject {
    /// Whether a request for the history asks for pool rewards and slashes
    var requestsPoolOperations: Bool { get }

    /// Whether what the screen shows was requested with pool rewards and slashes. Only then a payout of a pool
    /// is listed as a reward, so only then the transfers of the pool's own accounts are hidden. The filter of
    /// those transfers reads this on every check.
    var hidesPoolTransfers: Bool { get }

    /// Takes the answer of the network's runtime. Returns whether it changed what is requested: then the
    /// history has to be requested again from the first page.
    func apply(networkHasPools: Bool) -> Bool

    /// Tells that a page requested with pool operations, or a kept pool operation, has reached the screen.
    /// Returns whether it changed what is hidden: then the list has to apply its filters again.
    func confirmPoolOperationsShown() -> Bool
}

/// The one decision of an open history about pool operations. The request and the filter of transfers both
/// read it, so they cannot disagree: a transfer of a pool account is hidden only after the history was
/// requested with pool operations and that answer is on the screen, and a payout is never missing from the
/// list. A history source that refuses pool rewards switches them off for as long as this object lives.
final class PoolOperationsHistoryMode {
    private let chainName: String
    private let logger: LoggerProtocol
    private let mutex = NSLock()

    private var networkHasPools = false
    private var isRefusedBySource = false
    private var arePoolOperationsShown = false

    init(chainName: String, logger: LoggerProtocol) {
        self.chainName = chainName
        self.logger = logger
    }
}

extension PoolOperationsHistoryMode: PoolOperationsHistoryModeProtocol {
    var requestsPoolOperations: Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return networkHasPools && !isRefusedBySource
    }

    var hidesPoolTransfers: Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return networkHasPools && !isRefusedBySource && arePoolOperationsShown
    }

    func apply(networkHasPools newValue: Bool) -> Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard networkHasPools != newValue else {
            return false
        }

        networkHasPools = newValue

        // what is on the screen was requested the other way
        arePoolOperationsShown = false

        return !isRefusedBySource
    }

    func confirmPoolOperationsShown() -> Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard networkHasPools, !isRefusedBySource, !arePoolOperationsShown else {
            return false
        }

        arePoolOperationsShown = true

        return true
    }
}

extension PoolOperationsHistoryMode: SubqueryPoolRewardsPolicyProtocol {
    var requestsPoolRewards: Bool {
        requestsPoolOperations
    }

    func poolRewardsRefused() {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard !isRefusedBySource else {
            return
        }

        isRefusedBySource = true
        arePoolOperationsShown = false

        logger.warning("History source of \(chainName) has no pool rewards: pool payouts stay listed as transfers")
    }
}
