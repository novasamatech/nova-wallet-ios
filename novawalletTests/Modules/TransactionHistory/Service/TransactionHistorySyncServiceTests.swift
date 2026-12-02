import XCTest
@testable import novawallet
import Operation_iOS

/// The first page of a history is stored by a sync. When the history is requested again, the sync of the
/// previous request is stopped, and from then on it must not write: its page is of the previous kind and
/// would land over the page of the new request.
final class TransactionHistorySyncServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(HistorySourceStubURLProtocol.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(HistorySourceStubURLProtocol.self)
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    func testRunningSyncStoresItsPage() throws {
        // given
        let setup = try makeSetup()

        // when
        setup.service.setup()

        // then
        wait(for: [setup.completed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(setup.repository.models.map(\.identifier), [HistoryPayout.transferId])
    }

    // Stopping cancels the operations of a sync, but a save that has already started is out of its reach.
    // That save is staged here: the sync is told that it is stopped, the way `throttle()` tells it, while
    // its operations are left to run.
    func testStoppedSyncDoesNotStoreItsPageEvenWhenItsOperationsGoOn() throws {
        // given
        let setup = try makeSetup()
        setup.completed.isInverted = true
        setup.gate.close()

        setup.service.setup()

        // when
        setup.service.mutex.lock()
        setup.service.isActive = false
        setup.service.mutex.unlock()

        setup.gate.open()
        setup.operationQueue.waitUntilAllOperationsAreFinished()

        // then
        XCTAssertTrue(setup.repository.models.isEmpty)

        wait(for: [setup.completed], timeout: Constants.defaultExpectationDuration)
    }
}

private extension TransactionHistorySyncServiceTests {
    struct Setup {
        let service: TransactionHistorySyncService
        let repository: DataProviderRepositoryStub<TransactionHistoryItem>
        let operationQueue: OperationQueue
        let gate: HistorySourceGate
        let completed: XCTestExpectation
    }

    /// A sync of an account that got one transfer, against the stubbed history source
    func makeSetup() throws -> Setup {
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let accountId = AccountId.random(of: 32)!
        let payout = try HistoryPayout(
            to: accountId.toAddress(using: chainAsset.chain.chainFormat),
            chainAsset: chainAsset
        )

        let gate = HistorySourceGate()

        HistorySourceStubURLProtocol.reset { _ in
            gate.waitIfClosed()

            return .page(nodes: [payout.transfer])
        }

        addTeardownBlock {
            gate.open()
        }

        let mode = PoolOperationsHistoryMode(chainName: chainAsset.chain.name, logger: RecordingLogger())
        let remoteFactory = try XCTUnwrap(
            AssetHistoryFacade(poolRewardsPolicy: mode).createOperationFactory(for: chainAsset, filter: .all)
        )

        let repository = DataProviderRepositoryStub<TransactionHistoryItem>(models: [])
        let operationQueue = OperationQueue()
        let completed = XCTestExpectation(description: "Sync completed")

        let service = TransactionHistorySyncService(
            chainAsset: chainAsset,
            accountId: accountId,
            remoteOperationFactory: remoteFactory,
            repository: AnyDataProviderRepository(repository),
            pageSize: 10,
            operationQueue: operationQueue
        ) { _, _ in
            completed.fulfill()
        }

        return Setup(
            service: service,
            repository: repository,
            operationQueue: operationQueue,
            gate: gate,
            completed: completed
        )
    }
}
