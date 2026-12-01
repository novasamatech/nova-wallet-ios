import XCTest
@testable import novawallet

final class PoolOperationsHistoryModeTests: XCTestCase {
    private let chainName = "Pools chain"

    func testNothingIsRequestedOrHiddenUntilNetworkIsKnownToHavePools() {
        let mode = makeMode()

        XCTAssertFalse(mode.requestsPoolOperations)
        XCTAssertFalse(mode.hidesPoolTransfers)

        // pool operations kept from an earlier request do not count for a history requested without them
        XCTAssertFalse(mode.confirmPoolOperationsShown())
        XCTAssertFalse(mode.hidesPoolTransfers)
    }

    func testTransfersAreHiddenOnlyAfterRequestedPoolOperationsAreShown() {
        let mode = makeMode()

        XCTAssertTrue(mode.apply(networkHasPools: true))

        XCTAssertTrue(mode.requestsPoolOperations)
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

        XCTAssertTrue(mode.requestsPoolOperations)
        XCTAssertTrue(mode.hidesPoolTransfers)
    }

    func testNetworkWithoutPoolsAnyMoreShowsTransfersAtOnce() {
        let mode = makeMode()
        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(mode.confirmPoolOperationsShown())

        XCTAssertTrue(mode.apply(networkHasPools: false))

        XCTAssertFalse(mode.requestsPoolOperations)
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
        XCTAssertFalse(mode.requestsPoolOperations)
        XCTAssertFalse(mode.hidesPoolTransfers)

        // nothing brings pool operations back for this history: neither a page nor another runtime
        XCTAssertFalse(mode.confirmPoolOperationsShown())
        XCTAssertFalse(mode.apply(networkHasPools: false))
        XCTAssertFalse(mode.apply(networkHasPools: true))
        XCTAssertFalse(mode.requestsPoolOperations)
        XCTAssertFalse(mode.hidesPoolTransfers)

        XCTAssertEqual(logger.warnings.count, 1)
        XCTAssertEqual(logger.warnings.first?.contains(chainName), true)
    }

    private func makeMode() -> PoolOperationsHistoryMode {
        PoolOperationsHistoryMode(chainName: chainName, logger: RecordingLogger())
    }
}
