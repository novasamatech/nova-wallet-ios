import XCTest
@testable import novawallet
import Operation_iOS

/// The history under a filter chosen by the user, on a network with pools. The account got a payout of a pool
/// (a transfer from the pool's account and, in a history requested with pool rewards, a reward) and a
/// transfer from another account.
///
/// A list that includes rewards hides the transfer of the pool only after the rewards are in it. A list
/// without rewards lists no payout of a pool at all, as it was before the pool history followed the runtime.
final class TransactionHistoryUserFilterTests: XCTestCase {
    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(HistorySourceStubURLProtocol.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(HistorySourceStubURLProtocol.self)
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    // MARK: Filter chosen before the first request

    func testFilterChosenBeforeRuntimeAnswerIsTheOneFirstRequested() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))

        // when: the runtime has not answered yet, its answer comes with the next turn of the main queue
        let listed = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: .transfers)

        // then
        wait(for: [listed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 1)
        XCTAssertEqual(requests, [Request(transfers: true, rewards: false, poolRewards: false)])
    }

    // MARK: What a filter requests and what it hides

    func testTransfersFilterRequestsNoRewardsAndListsNoPayoutOfPool() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))

        let allListed = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        fixture.open()
        wait(for: [allListed], timeout: Constants.defaultExpectationDuration)

        // when
        let reloadsBefore = fixture.shown.shownOperations.count
        let transfersListed = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        fixture.presenter.historyFilterDidEdit(filter: .transfers)

        // then
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(requests.last, Request(transfers: true, rewards: false, poolRewards: false))

        // the transfer of the pool is hidden from the start, not only after a page
        let shownUnderFilter = fixture.shown.shownOperations.dropFirst(reloadsBefore)
        XCTAssertTrue(shownUnderFilter.allSatisfy { !$0.contains(HistoryPayout.transferId) })
    }

    func testRewardsFilterRequestsPoolRewardsAndListsPayoutAsReward() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))

        let allListed = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        fixture.open()
        wait(for: [allListed], timeout: Constants.defaultExpectationDuration)

        // when
        let rewardsListed = fixture.shown.expectShown([HistoryPayout.rewardId])
        fixture.presenter.historyFilterDidEdit(filter: .rewardsAndSlashes)

        // then
        wait(for: [rewardsListed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(requests.last, Request(transfers: false, rewards: true, poolRewards: true))
    }

    // a list with transfers and rewards is not the hybrid one of "all", and follows the same rule
    func testTransfersWithRewardsHideTransferOfPoolOnlyAfterRewardIsListed() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))

        // when
        let listed = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: [.transfers, .rewardsAndSlashes])

        // then
        wait(for: [listed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(requests, [Request(transfers: true, rewards: true, poolRewards: true)])
        assertPayoutWasNeverMissing(in: fixture.shown.shownOperations)
        assertPayoutWasNeverListedTwice(in: fixture.shown.shownOperations)
    }

    // MARK: The runtime gets known under a filter

    func testRuntimeKnownUnderRewardsFilterRepeatsRequestWithThatFilter() throws {
        // given
        let fixture = try makeFixture(runtime: .notBuilt)

        let requestedWithoutPools = fixture.view.expectLoadingStopped()
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: .rewardsAndSlashes)
        wait(for: [requestedWithoutPools], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rewardListed = fixture.shown.expectShown([HistoryPayout.rewardId])
        fixture.notifyRuntimeReady()

        // then
        wait(for: [rewardListed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 2)
        XCTAssertEqual(requests, [
            Request(transfers: false, rewards: true, poolRewards: false),
            Request(transfers: false, rewards: true, poolRewards: true)
        ])
    }

    func testRuntimeKnownUnderTransfersFilterKeepsFilterAndHidesTransferOfPool() throws {
        // given
        let fixture = try makeFixture(runtime: .notBuilt)

        let transfersListed = fixture.shown.expectShown([HistoryPayout.transferId, HistoryPayout.otherTransferId])
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: .transfers)
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let poolTransferHidden = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        let requestedAgain = fixture.view.expectLoadingStopped()
        fixture.notifyRuntimeReady()

        // then
        wait(for: [poolTransferHidden, requestedAgain], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 2)
        XCTAssertEqual(fixture.shown.shownOperations.last, [HistoryPayout.otherTransferId])

        let transfersOnly = Request(transfers: true, rewards: false, poolRewards: false)
        XCTAssertEqual(requests, [transfersOnly, transfersOnly])
    }

    // MARK: All -> Transfers -> All

    // The storage holds the payout as a transfer without its reward (the source has not indexed the reward
    // yet). A page of another filter must not make the list of "all" hide that transfer when the user comes
    // back: until the rewards arrive the transfer is the only record of the payout.
    func testStoredTransferOfPoolIsListedAgainUntilRewardsComeAfterFilterRoundTrip() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools), answersWithPayout: false)
        let payout = try HistoryPayout(to: fixture.address, chainAsset: fixture.chainAsset)
        let source = LaggingSource()

        HistorySourceStubURLProtocol.reset { query in
            guard query.contains(HistorySourceNode.transfersCondition) else {
                return .page(nodes: [])
            }

            guard source.hasIndexedReward, query.contains(HistorySourceNode.poolRewardsCondition) else {
                return .page(nodes: [payout.transfer, payout.otherTransfer])
            }

            source.gate.waitIfClosed()

            return .page(nodes: [payout.reward, payout.transfer, payout.otherTransfer])
        }

        addTeardownBlock {
            source.gate.open()
        }

        let allListed = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        let allRequested = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [allListed, allRequested], timeout: Constants.defaultExpectationDuration)

        let transfersListed = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        fixture.presenter.historyFilterDidEdit(filter: .transfers)
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        // when: the source has the reward now, and its answer is held back
        source.hasIndexedReward = true
        source.gate.close()

        let reloadsBefore = fixture.shown.shownOperations.count
        let storedTransferListed = fixture.shown.expectShown([HistoryPayout.transferId, HistoryPayout.otherTransferId])
        fixture.presenter.historyFilterDidEdit(filter: .all)

        // then: the stored transfer is listed while the source has not answered
        wait(for: [storedTransferListed], timeout: Constants.defaultExpectationDuration)

        let rewardListed = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        source.gate.open()
        wait(for: [rewardListed], timeout: Constants.defaultExpectationDuration)

        let shownSinceReturn = Array(fixture.shown.shownOperations.dropFirst(reloadsBefore))
        assertPayoutWasNeverMissing(in: shownSinceReturn)
        assertPayoutWasNeverListedTwice(in: shownSinceReturn)
    }

    // The history was requested again while the screen was open, because the runtime got known. What the
    // new request stored is as good as what an earlier opening stored: back on "all" the stored reward
    // hides the stored transfer of the pool at once, before the source answers.
    func testStoredRewardHidesStoredTransferAfterFilterRoundTripOnceRuntimeGotKnown() throws {
        // given
        let fixture = try makeFixture(runtime: .notBuilt, answersWithPayout: false)
        let payout = try HistoryPayout(to: fixture.address, chainAsset: fixture.chainAsset)
        let gate = HistorySourceGate()

        HistorySourceStubURLProtocol.reset { query in
            gate.waitIfClosed()

            return .page(nodes: payout.nodes(for: query))
        }

        addTeardownBlock {
            gate.open()
        }

        let listedWithoutPools = fixture.shown.expectShown([HistoryPayout.transferId, HistoryPayout.otherTransferId])
        let requestedWithoutPools = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [listedWithoutPools, requestedWithoutPools], timeout: Constants.defaultExpectationDuration)

        try fixture.registryState.set(.ready(.withPools))

        let listedWithPools = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        let requestedWithPools = fixture.view.expectLoadingStopped()
        fixture.notifyRuntimeReady()
        wait(for: [listedWithPools, requestedWithPools], timeout: Constants.defaultExpectationDuration)

        let transfersListed = fixture.shown.expectShown([HistoryPayout.otherTransferId])
        let transfersRequested = fixture.view.expectLoadingStopped()
        fixture.presenter.historyFilterDidEdit(filter: .transfers)
        wait(for: [transfersListed, transfersRequested], timeout: Constants.defaultExpectationDuration)

        // when: the source does not answer
        gate.close()

        let reloadsBefore = fixture.shown.shownOperations.count
        let storedListed = fixture.shown.expectShown([HistoryPayout.rewardId, HistoryPayout.otherTransferId])
        fixture.presenter.historyFilterDidEdit(filter: .all)

        // then: from the stored operations the list shows the reward without the transfer of the pool
        wait(for: [storedListed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 4)

        let answered = fixture.view.expectLoadingStopped()
        gate.open()
        wait(for: [answered], timeout: Constants.defaultExpectationDuration)

        let shownSinceReturn = Array(fixture.shown.shownOperations.dropFirst(reloadsBefore))
        assertPayoutWasNeverMissing(in: shownSinceReturn)
        assertPayoutWasNeverListedTwice(in: shownSinceReturn)
        XCTAssertEqual(shownSinceReturn.last, [HistoryPayout.rewardId, HistoryPayout.otherTransferId])
    }
}

private extension TransactionHistoryUserFilterTests {
    /// What a request asked its source for
    struct Request: Equatable {
        let transfers: Bool
        let rewards: Bool
        let poolRewards: Bool
    }

    var requests: [Request] {
        HistorySourceStubURLProtocol.receivedQueries.map { query in
            Request(
                transfers: query.contains(HistorySourceNode.transfersCondition),
                rewards: query.contains(HistorySourceNode.rewardsCondition),
                poolRewards: query.contains(HistorySourceNode.poolRewardsCondition)
            )
        }
    }

    func makeFixture(
        runtime: PoolsRuntimeState,
        answersWithPayout: Bool = true
    ) throws -> TransactionHistoryScreenFixture {
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset

        let fixture = try TransactionHistoryScreenFixture(
            chainAsset: chainAsset,
            registryState: PoolsRegistryStateHolder(chain: chainAsset.chain, runtime: runtime)
        )

        if answersWithPayout {
            let payout = try HistoryPayout(to: fixture.address, chainAsset: chainAsset)

            HistorySourceStubURLProtocol.reset { .page(nodes: payout.nodes(for: $0)) }
        }

        return fixture
    }
}

/// A source that gets the reward of a payout indexed later than its transfer
private final class LaggingSource {
    @Atomic(defaultValue: false) var hasIndexedReward: Bool

    let gate = HistorySourceGate()
}
