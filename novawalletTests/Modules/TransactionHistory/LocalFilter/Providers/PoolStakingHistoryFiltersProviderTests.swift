import XCTest
@testable import novawallet
import Operation_iOS

final class PoolStakingHistoryFiltersProviderTests: XCTestCase {
    func testPoolAccountsAreKnownByRuntimeWithoutStakingConfig() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: .ready(.withPools))

        XCTAssertEqual(filters.count, 1)
        XCTAssertTrue(filters.first is TransactionHistoryPoolTransfersFilter)
    }

    // The accounts of the pools come from the runtime; whether their transfers are hidden is up to the
    // history: only one requested with pool operations lists a payout as a reward too
    func testPoolTransferIsHiddenOnlyWhileHistoryShowsPoolOperations() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let mode = PoolOperationsHistoryMode(chainName: chainAsset.chain.name, logger: RecordingLogger())

        let filter = try XCTUnwrap(fetchFilters(for: chainAsset, runtime: .ready(.withPools), mode: mode).first)

        let poolPayout = AssetTransactionGenerator.generateExtrinsic(
            from: HistorySourceNode.poolAccountId(),
            chainAsset: chainAsset
        )
        let otherTransfer = AssetTransactionGenerator.generateExtrinsic(
            from: AccountId.random(of: 32)!,
            chainAsset: chainAsset
        )

        // the history was requested without pool operations
        XCTAssertTrue(filter.shouldDisplayOperation(model: poolPayout))

        // it is requested with them, the answer is not on the screen yet
        XCTAssertTrue(mode.apply(networkHasPools: true))
        XCTAssertTrue(filter.shouldDisplayOperation(model: poolPayout))

        // the answer is on the screen
        XCTAssertTrue(mode.confirmPoolOperationsShown())
        XCTAssertFalse(filter.shouldDisplayOperation(model: poolPayout))
        XCTAssertTrue(filter.shouldDisplayOperation(model: otherTransfer))

        // the source turned out to refuse pool rewards
        mode.poolRewardsRefused()
        XCTAssertTrue(filter.shouldDisplayOperation(model: poolPayout))
    }

    func testNothingIsHiddenWithoutPalletWhateverConfigSays() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: .ready(.withoutPools))

        XCTAssertTrue(filters.isEmpty)
    }

    func testRuntimeIsNotRequestedForOtherTokens() throws {
        let chain = ChainModelGenerator.generatePoolsChain(secondaryStakings: [.nominationPools])

        let filters = try fetchFilters(for: chain.secondaryPoolsChainAsset, runtime: nil)

        XCTAssertTrue(filters.isEmpty)
    }

    func testRuntimeIsNotRequestedForLightSyncChain() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: nil)

        XCTAssertTrue(filters.isEmpty)
    }

    // the sync mode is read from the registry, not from the chain the history was opened with
    func testPoolAccountsAreKnownOnceChainOfOpenHistoryIsInFullSync() throws {
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)

        let filters = try fetchFilters(
            for: openedWith.nativePoolsChainAsset,
            runtime: .ready(.withPools),
            currentChain: openedWith.updatingSyncMode(for: .full)
        )

        XCTAssertTrue(filters.first is TransactionHistoryPoolTransfersFilter)
    }

    // the history is not shown before its filters are known, so they must be known at once in every case below

    func testNothingIsHiddenAndNothingWaitsWhileRuntimeIsNotBuilt() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: .notBuilt)

        XCTAssertTrue(filters.isEmpty)
    }

    func testNothingIsHiddenWhenRegistryHasNoRuntime() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: .missing)

        XCTAssertTrue(filters.isEmpty)
    }

    func testNothingIsHiddenWhenRuntimeRequestFails() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let filters = try fetchFilters(for: chain.nativePoolsChainAsset, runtime: .failing)

        XCTAssertTrue(filters.isEmpty)
    }
}

private extension PoolStakingHistoryFiltersProviderTests {
    /// `currentChain` is the chain as the registry has it now, when it differs from the one the history was
    /// opened with. The registry is not asked about the chain of a token that is not native.
    func fetchFilters(
        for chainAsset: ChainAsset,
        runtime: PoolsRuntimeState?,
        currentChain: ChainModel? = nil,
        mode: PoolOperationsHistoryModeProtocol? = nil
    ) throws -> [TransactionHistoryLocalFilterProtocol] {
        let knownChain = chainAsset.asset.isUtility ? currentChain ?? chainAsset.chain : nil

        let provider = try PoolStakingHistoryFiltersProvider(
            chainAsset: chainAsset,
            poolsRuntimeFactory: PoolsRuntimeOperationFactory(
                chainRegistry: MockChainRegistryProtocol().applyingPools(chain: knownChain, runtime: runtime),
                logger: Logger.shared
            ),
            poolOperationsMode: mode ?? PoolOperationsHistoryMode(
                chainName: chainAsset.chain.name,
                logger: RecordingLogger()
            )
        )

        let wrapper = provider.createFiltersWrapper()

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
