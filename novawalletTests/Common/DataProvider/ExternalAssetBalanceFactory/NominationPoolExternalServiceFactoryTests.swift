import XCTest
@testable import novawallet
import Operation_iOS

final class NominationPoolExternalServiceFactoryTests: XCTestCase {
    private let accountId = AccountId.random(of: 32)!

    func testServiceIsCreatedForNativeTokenWithoutStakingConfig() {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        let services = makeFactory().createAutomaticSyncServices(
            for: chain.nativePoolsChainAsset,
            accountId: accountId
        )

        XCTAssertEqual(services.count, 1)
        XCTAssertTrue(services.first is PooledBalanceUpdatingService)
    }

    func testServiceIsNotCreatedForOtherTokensWhateverConfigSays() {
        let chain = ChainModelGenerator.generatePoolsChain(secondaryStakings: [.nominationPools])

        let services = makeFactory().createAutomaticSyncServices(
            for: chain.secondaryPoolsChainAsset,
            accountId: accountId
        )

        XCTAssertTrue(services.isEmpty)
    }

    func testServiceIsNotCreatedWithoutSyncedRuntime() {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)

        let services = makeFactory().createAutomaticSyncServices(
            for: chain.nativePoolsChainAsset,
            accountId: accountId
        )

        XCTAssertTrue(services.isEmpty)
    }
}

private extension NominationPoolExternalServiceFactoryTests {
    // The registry has no stubs: creating a service must neither need a connection or a runtime at that
    // moment nor ask for them, an unexpected call fails the test
    func makeFactory() -> NominationPoolExternalServiceFactory {
        NominationPoolExternalServiceFactory(
            storageFacade: SubstrateStorageTestFacade(),
            chainRegistry: MockChainRegistryProtocol(),
            eventCenter: MockEventCenterProtocol().applyingDefaultStub(),
            operationQueue: OperationQueue(),
            workingQueue: DispatchQueue(label: "io.novawallet.tests.pool.external.factory"),
            logger: Logger.shared
        )
    }
}
