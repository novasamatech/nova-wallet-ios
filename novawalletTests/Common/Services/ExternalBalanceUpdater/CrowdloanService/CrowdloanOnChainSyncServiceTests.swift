import XCTest
@testable import novawallet
import Cuckoo
import Operation_iOS

final class CrowdloanOnChainSyncServiceTests: XCTestCase {
    private enum Timing {
        // longer than the poll period of a predicate expectation
        static let syncTimeout: TimeInterval = 5
    }

    // throttle() of the base class stops a sync only while it is in progress, the subscription outlives it
    func testStoppedServiceReleasesSubscriptionOfCompletedSync() throws {
        // given
        let connection = SubscriptionRecordingEngine()
        let service = try makeService(with: connection)

        service.setup()
        wait(for: [connection.subscribed], timeout: Constants.defaultExpectationDuration)

        connection.deliverNoValue()

        let synced = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in !service.getIsSyncing() },
            object: nil
        )

        wait(for: [synced], timeout: Timing.syncTimeout)
        XCTAssertEqual(service.retryAttempt, 0)

        // when
        service.throttle()

        // then
        wait(for: [connection.cancelled], timeout: Constants.defaultExpectationDuration)
        XCTAssertFalse(service.getIsActive())
    }
}

private extension CrowdloanOnChainSyncServiceTests {
    func makeService(with connection: SubscriptionRecordingEngine) throws -> CrowdloanOnChainSyncService {
        let codingFactory = try RuntimeCodingServiceStub.createWestendCodingFactory()
        let runtimeProvider = MockRuntimeProviderProtocol()

        stub(runtimeProvider) { stub in
            stub.fetchCoderFactoryOperation().then {
                BaseOperation.createWithResult(codingFactory)
            }
        }

        let chainRegistry = MockChainRegistryProtocol()

        stub(chainRegistry) { stub in
            stub.getConnection(for: any()).thenReturn(connection)
            stub.getRuntimeProvider(for: any()).thenReturn(runtimeProvider)
        }

        return CrowdloanOnChainSyncService(
            operationFactory: NoCrowdloansOperationFactory(),
            chainRegistry: chainRegistry,
            repository: AnyDataProviderRepository(DataProviderRepositoryStub<CrowdloanContribution>(models: [])),
            accountId: AccountId.random(of: 32)!,
            chainId: Data.random(of: 32)!.toHex(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )
    }
}

/// A chain that has no crowdloans to contribute to: the service subscribes to nothing in particular and
/// its sync completes with the first answer of the node
private struct NoCrowdloansOperationFactory: AhOpsOperationFactoryProtocol {
    func fetchContributions(by _: ChainModel.Id) -> CompoundOperationWrapper<AhOpsPallet.ContributionMapping> {
        .createWithResult([:])
    }

    func fetchCrowdloans(by _: ChainModel.Id) -> CompoundOperationWrapper<AhOpsPallet.CrowdloanReserveMapping> {
        .createWithResult([:])
    }
}
