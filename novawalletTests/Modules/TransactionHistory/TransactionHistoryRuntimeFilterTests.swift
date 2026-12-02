import XCTest
@testable import novawallet
import Foundation_iOS
import Operation_iOS

/// The history does not wait for the runtime, so the filters of its list may be built without it. These tests
/// cover what makes that safe: the filters are built again when the runtime gets known, and the list applies
/// them to the operations it already has.
final class TransactionHistoryRuntimeFilterTests: XCTestCase {
    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(HistorySourceStubURLProtocol.self)
        HistorySourceStubURLProtocol.reset { _ in .history }
    }

    override func tearDown() {
        URLProtocol.unregisterClass(HistorySourceStubURLProtocol.self)
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    func testPoolAccountsGetKnownWhenRuntimeGetsKnown() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let fixture = try TransactionHistoryScreenFixture(
            chainAsset: chainAsset,
            registryState: PoolsRegistryStateHolder(chain: chainAsset.chain, runtime: .notBuilt)
        )

        let builtWithoutRuntime = fixture.output.expectLocalFilter()
        fixture.open()
        wait(for: [builtWithoutRuntime], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.output.knowsPoolAccounts, false)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rebuilt = fixture.output.expectLocalFilter()
        fixture.notifyRuntimeReady()

        // then
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.output.knowsPoolAccounts, true)
    }

    func testRuntimeOfAnotherChainChangesNothing() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let fixture = try TransactionHistoryScreenFixture(
            chainAsset: chainAsset,
            registryState: PoolsRegistryStateHolder(chain: chainAsset.chain, runtime: .notBuilt)
        )

        let requested = fixture.view.expectLoadingStopped()
        fixture.open()
        wait(for: [requested], timeout: Constants.defaultExpectationDuration)

        // when
        try fixture.registryState.set(.ready(.withPools))

        let rebuilt = fixture.output.expectLocalFilter()
        rebuilt.isInverted = true
        fixture.eventCenter.notify(with: RuntimeCoderCreated(chainId: "other"))

        // then
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(fixture.fetcherFactory.createdFetchers, 1)
    }

    func testRebuiltFilterIsAppliedToShownOperations() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let poolAccountPrefix = Data([0x6D, 0x6F, 0x64, 0x6C])
        let poolPayout = AssetTransactionGenerator.generateExtrinsic(
            from: poolAccountPrefix + Data(repeating: 1, count: 28),
            chainAsset: chainAsset
        )

        let view = HistoryViewSpy()
        let viewModelFactory = ShownOperationsRecordingFactory()
        let presenter = TransactionHistoryPresenter(
            address: poolPayout.receiver ?? "",
            interactor: HistoryInteractorDummy(),
            wireframe: HistoryWireframeDummy(),
            viewModelFactory: viewModelFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )
        presenter.view = view

        presenter.didReceive(changes: [.insert(newItem: poolPayout)])
        presenter.didReceive(localFilter: TransactionHistoryAndPredicate(innerFilters: []))

        XCTAssertEqual(viewModelFactory.shownOperations.last, [poolPayout.identifier])

        // when
        let poolFilter = TransactionHistoryAccountPrefixFilter(accountPrefix: poolAccountPrefix, chainAsset: chainAsset)
        presenter.didReceive(localFilter: TransactionHistoryAndPredicate(innerFilters: [poolFilter]))

        // then
        XCTAssertEqual(viewModelFactory.shownOperations.last, [])
    }
}
