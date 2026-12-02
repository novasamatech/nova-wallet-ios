import XCTest
@testable import novawallet
import Operation_iOS

/// A payout of a pool is listed as a reward only in a history requested with pool operations, and as a
/// transfer from an account of the pool in any other. These tests open a history against a source that
/// answers both ways and check that the payout is in the list at every moment, exactly once in the end.
final class TransactionHistoryPoolOperationsTests: XCTestCase {
    private let poolRewardField = "poolReward"

    private var payoutTransfer: String { HistorySourceNode.operationId("100-1") }
    private var payoutReward: String { HistorySourceNode.operationId("100-2") }
    private var olderTransfer: String { HistorySourceNode.operationId("90-1") }

    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(HistorySourceStubURLProtocol.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(HistorySourceStubURLProtocol.self)
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    // MARK: The runtime gets known while the history is open

    func testHistoryIsRequestedAgainOnceWhenRuntimeGetsKnownAndTransferIsHiddenOnlyAfterIt() throws {
        // given
        let fixture = try makeFixture(runtime: .notBuilt)
        try answerWithPayout(to: fixture)

        let requestedWithoutPools = fixture.view.expectLoadingStopped()
        let transferShown = fixture.shown.expectShown([payoutTransfer])
        fixture.open()
        wait(for: [requestedWithoutPools, transferShown], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards, [false])

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.notifyRuntimeReady()

        // then
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards, [false, true])
        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 2)
        assertPayoutWasNeverMissing(in: fixture)

        // one more runtime of the same kind changes nothing in what is requested
        let rebuilt = fixture.output.expectLocalFilter()
        fixture.notifyRuntimeReady()
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 2)
        XCTAssertEqual(fixture.shown.shownOperations.last, [payoutReward])
    }

    // A history opened while its network was in light sync keeps that chain. The network gets to full sync
    // for another reason, its runtime gets built, and the history must follow.
    func testHistoryIsRequestedAgainWhenChainOfOpenHistoryGetsToFullSync() throws {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let fixture = try makeFixture(for: openedWith.nativePoolsChainAsset, runtime: .missing)
        try answerWithPayout(to: fixture)

        let requestedWithoutPools = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [requestedWithoutPools], timeout: Constants.defaultExpectationDuration)

        // when
        fixture.registryState.chain = openedWith.updatingSyncMode(for: .full)
        try fixture.registryState.set(.ready(.withPools))

        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.notifyRuntimeReady()

        // then
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards, [false, true])
        assertPayoutWasNeverMissing(in: fixture)
    }

    // The pages loaded by the request without pool operations do not belong to the new request: they leave
    // the list with its first page instead of staying there with their pool transfers hidden.
    func testPagesOfPreviousRequestLeaveListWithFirstPageOfNewRequest() throws {
        // given
        let fixture = try makeFixture(runtime: .notBuilt)
        let address = fixture.address
        let poolAddress = try HistorySourceNode.poolAccountId().toAddress(using: fixture.chainAsset.chain.chainFormat)
        let otherAddress = try AccountId.random(of: 32)!.toAddress(using: fixture.chainAsset.chain.chainFormat)

        let transfer = HistorySourceNode.transfer(identifier: "100-1", from: poolAddress, to: address, block: 100)
        let reward = HistorySourceNode.poolReward(identifier: "100-2", address: address, block: 100)
        let older = HistorySourceNode.transfer(identifier: "90-1", from: otherAddress, to: address, block: 90)

        HistorySourceStubURLProtocol.reset { [poolRewardField] query in
            if query.contains("after: \"next\"") {
                return .page(nodes: [older])
            }

            let nodes = query.contains(poolRewardField) ? [reward, transfer] : [transfer]

            return .page(nodes: nodes, endCursor: "next")
        }

        let firstPageShown = fixture.shown.expectShown([payoutTransfer])
        let firstPageRequested = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [firstPageRequested, firstPageShown], timeout: Constants.defaultExpectationDuration)

        let secondPageShown = fixture.shown.expectShown([payoutTransfer, olderTransfer])
        fixture.presenter.loadNext()
        wait(for: [secondPageShown], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.notifyRuntimeReady()

        // then
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards, [false, false, true])
        assertPayoutWasNeverMissing(in: fixture)
    }

    // MARK: The runtime is known when the history opens

    func testHistoryRequestedWithPoolRewardsHidesTransferWithoutAnotherRequest() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))
        try answerWithPayout(to: fixture)

        // when
        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.open()

        // then
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards, [true])
        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 1)
        assertPayoutWasNeverMissing(in: fixture)
    }

    func testRuntimeUpgradeWithKnownPoolsDoesNotRequestHistoryAgain() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))
        try answerWithPayout(to: fixture)

        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.open()
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rebuilt = fixture.output.expectLocalFilter()
        fixture.notifyRuntimeReady()

        // then: the filters are built again, the history is not requested again
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 1)
        XCTAssertEqual(queriesWithPoolRewards, [true])
        XCTAssertEqual(fixture.output.knowsPoolAccounts, true)
        XCTAssertEqual(fixture.shown.shownOperations.last, [payoutReward])
    }

    // What an earlier opening stored is shown before the source answers: with the rewards among it the
    // transfers are hidden at once, the way they were when the history was closed.
    func testStoredPayoutIsShownOnceBeforeSourceAnswers() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let storageFacade = SubstrateStorageTestFacade()
        let accountId = AccountId.random(of: 32)!

        let earlier = try makeFixture(
            for: chainAsset,
            runtime: .ready(.withPools),
            accountId: accountId,
            storageFacade: storageFacade
        )
        try answerWithPayout(to: earlier)

        let stored = earlier.shown.expectShown([payoutReward])

        withExtendedLifetime(earlier) {
            earlier.open()
            wait(for: [stored], timeout: Constants.defaultExpectationDuration)
        }

        // when: the source does not answer any more
        HistorySourceStubURLProtocol.reset()

        let fixture = try makeFixture(
            for: chainAsset,
            runtime: .ready(.withPools),
            accountId: accountId,
            storageFacade: storageFacade
        )

        let rewardShownAlone = fixture.shown.expectShown([payoutReward])
        fixture.open()

        // then
        wait(for: [rewardShownAlone], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(queriesWithPoolRewards.contains(false), false)
        assertPayoutWasNeverMissing(in: fixture)
    }

    // MARK: A network without a history source

    // Nothing is requested there, so nothing tells that payouts are listed as rewards: what the storage
    // has stays in the list, however often the filters are built
    func testStoredTransferOfPoolStaysListedWithoutHistorySource() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain(hasHistorySource: false).nativePoolsChainAsset
        let storageFacade = SubstrateStorageTestFacade()
        let fixture = try makeFixture(for: chainAsset, runtime: .ready(.withPools), storageFacade: storageFacade)

        let storedTransfer = AssetTransactionGenerator.generateExtrinsic(
            from: HistorySourceNode.poolAccountId(),
            to: fixture.accountId,
            chainAsset: chainAsset
        )

        let repository = SubstrateRepositoryFactory(storageFacade: storageFacade).createUtilityAssetTxRepository(
            for: fixture.address,
            chainId: chainAsset.chain.chainId,
            assetId: chainAsset.asset.assetId,
            source: .substrate
        )

        OperationQueue().addOperations([repository.saveOperation({ [storedTransfer] }, { [] })], waitUntilFinished: true)

        HistorySourceStubURLProtocol.reset()

        // when
        let listed = fixture.shown.expectShown([storedTransfer.identifier])
        fixture.open()
        wait(for: [listed], timeout: Constants.defaultExpectationDuration)

        let rebuilt = fixture.output.expectLocalFilter()
        fixture.notifyRuntimeReady()
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        // then
        XCTAssertEqual(fixture.shown.shownOperations.last, [storedTransfer.identifier])
        XCTAssertFalse(fixture.poolOperationsMode.hidesPoolTransfers)
        XCTAssertTrue(HistorySourceStubURLProtocol.receivedQueries.isEmpty)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    // MARK: The source refuses pool rewards

    func testRefusedPoolRewardsKeepTransfersListedAndAreNotAskedAgain() throws {
        // given
        let fixture = try makeFixture(runtime: .ready(.withPools))
        let address = fixture.address
        let poolAddress = try HistorySourceNode.poolAccountId().toAddress(using: fixture.chainAsset.chain.chainFormat)

        let transfer = HistorySourceNode.transfer(identifier: "100-1", from: poolAddress, to: address, block: 100)
        let older = HistorySourceNode.transfer(identifier: "90-1", from: poolAddress, to: address, block: 90)

        HistorySourceStubURLProtocol.reset { [poolRewardField] query in
            if query.contains(poolRewardField) {
                return .raw(status: 400, body: CapturedHistoryRefusal.poolRewardField)
            }

            return query.contains("after: \"next\"")
                ? .page(nodes: [older])
                : .page(nodes: [transfer], endCursor: "next")
        }

        // when
        let firstPageRequested = fixture.view.expectLoadingStopped()
        let firstPageShown = fixture.shown.expectShown([payoutTransfer])
        fixture.open()
        wait(for: [firstPageRequested, firstPageShown], timeout: Constants.defaultExpectationDuration)

        let secondPageShown = fixture.shown.expectShown([payoutTransfer, olderTransfer])
        fixture.presenter.loadNext()
        wait(for: [secondPageShown], timeout: Constants.defaultExpectationDuration)

        // a runtime upgrade does not make the history ask the source again either
        let rebuilt = fixture.output.expectLocalFilter()
        fixture.notifyRuntimeReady()
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        // then
        XCTAssertEqual(queriesWithPoolRewards, [true, false, false])
        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 1)
        XCTAssertEqual(fixture.shown.shownOperations.last, [payoutTransfer, olderTransfer])
        XCTAssertEqual(fixture.output.knowsPoolAccounts, true)

        let warnings = fixture.logger.warnings.filter { $0.contains(fixture.chainAsset.chain.name) }
        XCTAssertEqual(warnings.count, 1)
    }

    // MARK: Which networks and tokens are asked for pool rewards

    func testPoolRewardsAreRequestedByRuntimeWithoutStakingConfig() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: .ready(.withPools)), [true])
    }

    func testPoolRewardsAreNotRequestedWithoutPalletWhateverConfigSays() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.relaychain, .nominationPools])

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: .ready(.withoutPools)), [false])
    }

    func testRuntimeIsNotRequestedForOtherTokens() throws {
        let chain = ChainModelGenerator.generatePoolsChain(secondaryStakings: [.nominationPools])

        XCTAssertEqual(try openHistory(for: chain.secondaryPoolsChainAsset, runtime: nil), [false])
    }

    func testRuntimeIsNotRequestedForLightSyncChain() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: nil), [false])
    }

    // the sync mode is read from the registry, not from the chain the history was opened with
    func testPoolRewardsAreRequestedOnceChainOfOpenedHistoryIsInFullSync() throws {
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)

        let queries = try openHistory(
            for: openedWith.nativePoolsChainAsset,
            runtime: .ready(.withPools),
            currentChain: openedWith.updatingSyncMode(for: .full)
        )

        XCTAssertEqual(queries, [true])
    }

    // the history never waits for the runtime and never fails because of it

    func testHistoryIsRequestedWithoutPoolRewardsWhileRuntimeIsNotBuilt() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: .notBuilt), [false])
    }

    func testHistoryIsRequestedWithoutPoolRewardsWhenRegistryHasNoRuntime() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: .missing), [false])
    }

    func testHistoryIsRequestedWithoutPoolRewardsWhenRuntimeRequestFails() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        XCTAssertEqual(try openHistory(for: chain.nativePoolsChainAsset, runtime: .failing), [false])
    }
}

private extension TransactionHistoryPoolOperationsTests {
    /// For every request the source received so far, whether it asked for pool rewards
    var queriesWithPoolRewards: [Bool] {
        HistorySourceStubURLProtocol.receivedQueries.map { $0.contains(poolRewardField) }
    }

    /// `currentChain` is the chain as the registry has it now, when it differs from the one the history is
    /// opened with. The registry is not asked about the chain of a token that is not native, and a runtime
    /// passed as nil must not be asked for at all.
    func makeFixture(
        for chainAsset: ChainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset,
        runtime: PoolsRuntimeState?,
        currentChain: ChainModel? = nil,
        accountId: AccountId = AccountId.random(of: 32)!,
        storageFacade: StorageFacadeProtocol = SubstrateStorageTestFacade()
    ) throws -> TransactionHistoryScreenFixture {
        let knownChain = chainAsset.asset.isUtility ? currentChain ?? chainAsset.chain : nil

        return try TransactionHistoryScreenFixture(
            chainAsset: chainAsset,
            registryState: PoolsRegistryStateHolder(chain: knownChain, runtime: runtime),
            accountId: accountId,
            storageFacade: storageFacade
        )
    }

    /// The account of the history got one payout of a pool. A request with pool rewards is answered with the
    /// reward and the transfer that paid it, a request without them with the transfer only.
    func answerWithPayout(to fixture: TransactionHistoryScreenFixture) throws {
        let address = fixture.address
        let poolAddress = try HistorySourceNode.poolAccountId().toAddress(using: fixture.chainAsset.chain.chainFormat)

        let transfer = HistorySourceNode.transfer(identifier: "100-1", from: poolAddress, to: address, block: 100)
        let reward = HistorySourceNode.poolReward(identifier: "100-2", address: address, block: 100)

        HistorySourceStubURLProtocol.reset { [poolRewardField] query in
            .page(nodes: query.contains(poolRewardField) ? [reward, transfer] : [transfer])
        }
    }

    /// Opens the history against a source without operations and tells, for every request it got until the
    /// first page was received, whether it asked for pool rewards
    func openHistory(
        for chainAsset: ChainAsset,
        runtime: PoolsRuntimeState?,
        currentChain: ChainModel? = nil
    ) throws -> [Bool] {
        let fixture = try makeFixture(for: chainAsset, runtime: runtime, currentChain: currentChain)

        HistorySourceStubURLProtocol.reset { _ in .history }

        let requested = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [requested], timeout: Constants.defaultExpectationDuration)

        XCTAssertTrue(fixture.output.errors.isEmpty)

        return queriesWithPoolRewards
    }

    /// From the moment the payout got into the list, every state of the list had its transfer or its reward
    func assertPayoutWasNeverMissing(
        in fixture: TransactionHistoryScreenFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let payout: Set<String> = [payoutTransfer, payoutReward]
        let sinceListed = fixture.shown.shownOperations.drop { $0.isDisjoint(with: payout) }

        XCTAssertFalse(sinceListed.isEmpty, file: file, line: line)
        XCTAssertTrue(sinceListed.allSatisfy { !$0.isDisjoint(with: payout) }, file: file, line: line)
    }
}
