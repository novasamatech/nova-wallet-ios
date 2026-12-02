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
    private var payoutTransfer: String { HistorySourceNode.operationId("100-1") }
    private var payoutReward: String { HistorySourceNode.operationId("100-2") }
    private var otherTransfer: String { HistorySourceNode.operationId("90-1") }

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
        let listed = fixture.shown.expectShown([otherTransfer])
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

        let allListed = fixture.shown.expectShown([payoutReward, otherTransfer])
        fixture.open()
        wait(for: [allListed], timeout: Constants.defaultExpectationDuration)

        // when
        let reloadsBefore = fixture.shown.shownOperations.count
        let transfersListed = fixture.shown.expectShown([otherTransfer])
        fixture.presenter.historyFilterDidEdit(filter: .transfers)

        // then
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(requests.last, Request(transfers: true, rewards: false, poolRewards: false))

        // the transfer of the pool is hidden from the start, not only after a page
        let shownUnderFilter = fixture.shown.shownOperations.dropFirst(reloadsBefore)
        XCTAssertTrue(shownUnderFilter.allSatisfy { !$0.contains(payoutTransfer) })
    }

    func testRewardsFilterRequestsPoolRewardsAndListsPayoutAsReward() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))

        let allListed = fixture.shown.expectShown([payoutReward, otherTransfer])
        fixture.open()
        wait(for: [allListed], timeout: Constants.defaultExpectationDuration)

        // when
        let rewardsListed = fixture.shown.expectShown([payoutReward])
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
        let listed = fixture.shown.expectShown([payoutReward, otherTransfer])
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: [.transfers, .rewardsAndSlashes])

        // then
        wait(for: [listed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(requests, [Request(transfers: true, rewards: true, poolRewards: true)])
        assertPayoutWasNeverMissing(in: fixture.shown.shownOperations)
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

        let rewardListed = fixture.shown.expectShown([payoutReward])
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

        let transfersListed = fixture.shown.expectShown([payoutTransfer, otherTransfer])
        fixture.open()
        fixture.presenter.historyFilterDidEdit(filter: .transfers)
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let poolTransferHidden = fixture.shown.expectShown([otherTransfer])
        let requestedAgain = fixture.view.expectLoadingStopped()
        fixture.notifyRuntimeReady()

        // then
        wait(for: [poolTransferHidden, requestedAgain], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 2)
        XCTAssertEqual(fixture.shown.shownOperations.last, [otherTransfer])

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
        let chainFormat = fixture.chainAsset.chain.chainFormat
        let poolAddress = try HistorySourceNode.poolAccountId().toAddress(using: chainFormat)
        let otherAddress = try AccountId.random(of: 32)!.toAddress(using: chainFormat)

        let reward = HistorySourceNode.poolReward(identifier: "100-2", address: fixture.address, block: 100)
        let transfer = HistorySourceNode.transfer(
            identifier: "100-1",
            from: poolAddress,
            to: fixture.address,
            block: 100
        )
        let other = HistorySourceNode.transfer(identifier: "90-1", from: otherAddress, to: fixture.address, block: 90)

        let source = LaggingSource()

        HistorySourceStubURLProtocol.reset { query in
            guard query.contains(HistorySourceNode.transfersCondition) else {
                return .page(nodes: [])
            }

            guard source.hasIndexedReward, query.contains(HistorySourceNode.poolRewardsCondition) else {
                return .page(nodes: [transfer, other])
            }

            // the answer with the reward is held back until the test has looked at the list
            source.answerAllowed.wait()

            return .page(nodes: [reward, transfer, other])
        }

        addTeardownBlock {
            source.answerAllowed.signal()
        }

        let allListed = fixture.shown.expectShown([otherTransfer])
        let allRequested = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [allListed, allRequested], timeout: Constants.defaultExpectationDuration)

        let transfersListed = fixture.shown.expectShown([otherTransfer])
        fixture.presenter.historyFilterDidEdit(filter: .transfers)
        wait(for: [transfersListed], timeout: Constants.defaultExpectationDuration)

        // when
        source.hasIndexedReward = true

        let reloadsBefore = fixture.shown.shownOperations.count
        let storedTransferListed = fixture.shown.expectShown([payoutTransfer, otherTransfer])
        fixture.presenter.historyFilterDidEdit(filter: .all)

        // then: the stored transfer is listed while the source has not answered
        wait(for: [storedTransferListed], timeout: Constants.defaultExpectationDuration)

        let rewardListed = fixture.shown.expectShown([payoutReward, otherTransfer])
        source.answerAllowed.signal()
        wait(for: [rewardListed], timeout: Constants.defaultExpectationDuration)

        assertPayoutWasNeverMissing(in: Array(fixture.shown.shownOperations.dropFirst(reloadsBefore)))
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
            let nodes = try HistorySourceNode.payoutAndTransfer(to: fixture.address, chainAsset: chainAsset)

            HistorySourceStubURLProtocol.reset { .page(nodes: nodes($0)) }
        }

        return fixture
    }

    /// From the moment the payout got into the list, every state of the list had its transfer or its reward
    func assertPayoutWasNeverMissing(
        in shownOperations: [Set<String>],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let payout: Set<String> = [payoutTransfer, payoutReward]
        let sinceListed = shownOperations.drop { $0.isDisjoint(with: payout) }

        XCTAssertFalse(sinceListed.isEmpty, file: file, line: line)
        XCTAssertTrue(sinceListed.allSatisfy { !$0.isDisjoint(with: payout) }, file: file, line: line)
    }
}

/// A source that gets the reward of a payout indexed later than its transfer, and whose answer with the
/// reward waits until the test allows it
private final class LaggingSource {
    @Atomic(defaultValue: false) var hasIndexedReward: Bool

    let answerAllowed = DispatchSemaphore(value: 0)
}
