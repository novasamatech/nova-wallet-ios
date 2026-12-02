import XCTest
@testable import novawallet

final class PoolOperationsHistoryModeTests: XCTestCase {
    private let chainName = "Pools chain"

    func testNothingIsRequestedOrHiddenUntilNetworkIsKnownToHavePools() {
        let mode = makeMode()

        XCTAssertFalse(mode.requestsPoolRewards)
        XCTAssertFalse(mode.hidesPoolTransfers)

        // pool operations kept from an earlier request do not count for a history requested without them
        XCTAssertFalse(mode.confirmPoolOperationsShown())
        XCTAssertFalse(mode.hidesPoolTransfers)
    }

    func testTransfersAreHiddenOnlyAfterRequestedPoolOperationsAreShown() {
        let mode = makeMode()

        XCTAssertTrue(mode.apply(networkHasPools: true))

        XCTAssertTrue(mode.requestsPoolRewards)
        XCTAssertFalse(mode.hidesPoolTransfers)

        XCTAssertTrue(mode.confirmPoolOperationsShown())

        XCTAssertTrue(mode.hidesPoolTransfers)

        // told once more, it changes nothing
        XCTAssertFalse(mode.confirmPoolOperationsShown())
        XCTAssertTrue(mode.hidesPoolTransfers)
    }

    func testSameAnswerOfRuntimeAsksForNoNewRequest() {
        let mode = makeMode()

        XCTAssertFalse(mode.apply(networkHasPools: false))

        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.confirmPoolOperationsShown())

        XCTAssertFalse(mode.apply(networkHasPools: true))

        XCTAssertTrue(mode.requestsPoolRewards)
        XCTAssertTrue(mode.hidesPoolTransfers)
    }

    func testNetworkWithoutPoolsAnyMoreShowsTransfersAtOnce() {
        let mode = makeMode()
        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.confirmPoolOperationsShown())

        XCTAssertTrue(mode.apply(networkHasPools: false))

        XCTAssertFalse(mode.requestsPoolRewards)
        XCTAssertFalse(mode.hidesPoolTransfers)
    }

    func testRefusalOfSourceIsRememberedAndLoggedOnce() {
        let logger = RecordingLogger()
        let mode = PoolOperationsHistoryMode(chainName: chainName, logger: logger)
        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.confirmPoolOperationsShown())

        mode.poolRewardsRefused()
        mode.poolRewardsRefused()

        XCTAssertFalse(mode.requestsPoolRewards)
        XCTAssertFalse(mode.requestsPoolRewards)
        XCTAssertFalse(mode.hidesPoolTransfers)

        // nothing brings pool operations back for this history: neither a page nor another runtime
        XCTAssertFalse(mode.confirmPoolOperationsShown())
        XCTAssertFalse(mode.apply(networkHasPools: false))
        XCTAssertFalse(mode.apply(networkHasPools: true))
        XCTAssertFalse(mode.requestsPoolRewards)
        XCTAssertFalse(mode.hidesPoolTransfers)

        XCTAssertEqual(logger.warnings.count, 1)
        XCTAssertEqual(logger.warnings.first?.contains(chainName), true)
    }

    // MARK: Filter chosen by the user

    // A list without rewards shows no payout of a pool at all, the way it was before the pool history
    // followed the runtime: the transfers are hidden as soon as the network is known to have pools.
    func testListWithoutRewardsHidesPoolTransfersAtOnce() {
        let mode = makeMode()
        XCTAssertTrue(mode.apply(networkHasPools: true))

        for filter in [WalletHistoryFilter.transfers, [.transfers, .extrinsics, .swaps]] {
            mode.startList(for: filter)

            XCTAssertTrue(mode.hidesPoolTransfers)

            // a page of such a list was not requested with pool rewards and proves nothing
            XCTAssertFalse(mode.confirmPoolOperationsShown())
        }

        // back in a list with rewards the transfers wait for the rewards again
        mode.startList(for: .all)

        XCTAssertFalse(mode.hidesPoolTransfers)
    }

    func testListWithoutRewardsHidesNothingWithoutPoolsOrAfterRefusal() {
        let mode = makeMode()
        mode.startList(for: .transfers)

        XCTAssertFalse(mode.hidesPoolTransfers)

        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.hidesPoolTransfers)

        mode.poolRewardsRefused()

        XCTAssertFalse(mode.hidesPoolTransfers)
    }

    func testNewListForgetsThatPoolOperationsWereShown() {
        let mode = makeMode()
        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.confirmPoolOperationsShown())

        for filter in [WalletHistoryFilter.all, .rewardsAndSlashes, [.transfers, .rewardsAndSlashes]] {
            mode.startList(for: filter)

            XCTAssertFalse(mode.hidesPoolTransfers)
            XCTAssertTrue(mode.requestsPoolRewards)

            XCTAssertTrue(mode.confirmPoolOperationsShown())
            XCTAssertTrue(mode.hidesPoolTransfers)
        }
    }

    private func makeMode() -> PoolOperationsHistoryMode {
        PoolOperationsHistoryMode(chainName: chainName, logger: RecordingLogger())
    }
}
