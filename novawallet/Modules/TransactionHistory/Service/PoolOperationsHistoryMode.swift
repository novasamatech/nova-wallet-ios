import Foundation

protocol PoolOperationsHistoryModeProtocol: AnyObject {
    /// Whether the transfers of a pool's own accounts are hidden at the moment. The filter of those transfers
    /// reads this on every check.
    var hidesPoolTransfers: Bool { get }

    /// Takes the answer of the network's runtime. Returns whether it changed what is requested: then the
    /// history has to be requested again from the first page.
    func apply(networkHasPools: Bool) -> Bool

    /// The list is emptied and filled anew for a filter chosen by the user. What it gets from now on decides
    /// again whether the transfers are hidden.
    func startList(for filter: WalletHistoryFilter)

    /// Tells that pool operations have reached the list: a page that the source was asked for, or a pool
    /// operation kept in the storage. Returns whether it changed what is hidden: then the list has to
    /// apply its filters again.
    func confirmPoolOperationsShown() -> Bool
}

/// The one decision of an open history about pool operations. The request and the filter of transfers both
/// read it, so they cannot disagree.
///
/// A payout of a pool is listed as a reward only in a history requested with pool rewards; anywhere else the
/// transfer from the pool's account is its only record. So, on a network with pools:
/// - a list that includes rewards hides the transfers of pool accounts only after the history was requested
///   with pool rewards and that answer is in the list: a payout is never missing from it;
/// - a list filtered to exclude rewards hides them at once. It lists no payout of a pool at all, the way it
///   was before the pool history followed the runtime;
/// - a history source that refuses pool rewards switches all of it off for as long as this object lives:
///   pool rewards are not requested again and the transfers stay listed under every filter.
final class PoolOperationsHistoryMode {
    private let chainName: String
    private let logger: LoggerProtocol
    private let mutex = NSLock()

    private var networkHasPools = false
    private var isRefusedBySource = false
    private var listIncludesRewards = true
    private var arePoolOperationsShown = false

    init(chainName: String, logger: LoggerProtocol) {
        self.chainName = chainName
        self.logger = logger
    }

    /// Whether a request for the history asks for pool rewards. Read under the mutex.
    private var arePoolRewardsRequested: Bool {
        networkHasPools && !isRefusedBySource
    }
}

extension PoolOperationsHistoryMode: PoolOperationsHistoryModeProtocol {
    var hidesPoolTransfers: Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard arePoolRewardsRequested else {
            return false
        }

        return !listIncludesRewards || arePoolOperationsShown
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

    func startList(for filter: WalletHistoryFilter) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        listIncludesRewards = filter.contains(.rewardsAndSlashes)
        arePoolOperationsShown = false
    }

    func confirmPoolOperationsShown() -> Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        // a list without rewards is not requested with pool rewards, whatever page it gets
        guard arePoolRewardsRequested, listIncludesRewards, !arePoolOperationsShown else {
            return false
        }

        arePoolOperationsShown = true

        return true
    }
}

extension PoolOperationsHistoryMode: SubqueryPoolRewardsPolicyProtocol {
    var requestsPoolRewards: Bool {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return arePoolRewardsRequested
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
