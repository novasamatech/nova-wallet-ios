import XCTest
@testable import novawallet
import Operation_iOS

final class ExternalBalanceLocalSubscriptionFactoryTests: XCTestCase {
    private let accountId = AccountId.random(of: 32)!

    // A provider keeps the services it was created with: the crowdloan sync alone while the chain is in light
    // sync. Once the pool stake can be synced too, the same token must get a provider that has both.
    func testTokenGetsOwnProviderOncePoolSyncBecomesPossible() throws {
        // given
        let chain = ChainModelGenerator.generatePoolsChain(syncMode: .light, hasCrowdloans: true)
        let serviceFactory = SyncServiceFactorySpy()
        let factory = makeFactory(with: serviceFactory)

        // when
        let lightSyncProvider = try XCTUnwrap(
            factory.getExternalAssetBalanceProvider(for: accountId, chainAsset: chain.nativePoolsChainAsset)
        )

        let sameProvider = try XCTUnwrap(
            factory.getExternalAssetBalanceProvider(for: accountId, chainAsset: chain.nativePoolsChainAsset)
        )

        let fullSyncProvider = try XCTUnwrap(
            factory.getExternalAssetBalanceProvider(
                for: accountId,
                chainAsset: chain.updatingSyncMode(for: .full).nativePoolsChainAsset
            )
        )

        // then
        XCTAssertTrue(lightSyncProvider === sameProvider)
        XCTAssertFalse(lightSyncProvider === fullSyncProvider)
        XCTAssertEqual(
            serviceFactory.requestedChainAssets.map(\.externalBalanceSources),
            [.crowdloans, [.crowdloans, .nominationPools]]
        )
    }

    func testTokenGetsOwnProviderWhenCrowdloansAppearInConfig() throws {
        // given
        let chain = ChainModelGenerator.generatePoolsChain()
        let chainWithCrowdloans = ChainModelGenerator.generatePoolsChain(chainId: chain.chainId, hasCrowdloans: true)
        let serviceFactory = SyncServiceFactorySpy()
        let factory = makeFactory(with: serviceFactory)

        // when
        let provider = try XCTUnwrap(
            factory.getExternalAssetBalanceProvider(for: accountId, chainAsset: chain.nativePoolsChainAsset)
        )

        let providerWithCrowdloans = try XCTUnwrap(
            factory.getExternalAssetBalanceProvider(
                for: accountId,
                chainAsset: chainWithCrowdloans.nativePoolsChainAsset
            )
        )

        // then
        XCTAssertFalse(provider === providerWithCrowdloans)
        XCTAssertEqual(
            serviceFactory.requestedChainAssets.map(\.externalBalanceSources),
            [.nominationPools, [.nominationPools, .crowdloans]]
        )
    }

    // stopSyncUp() called from outside does not take the lock of a service and races with its callbacks
    func testReleasedProviderStopsItsServicesThroughThrottle() throws {
        // given
        let chain = ChainModelGenerator.generatePoolsChain()
        let serviceFactory = SyncServiceFactorySpy()
        let factory = makeFactory(with: serviceFactory)

        // when
        // nothing may keep the provider after this scope, the autorelease pool of the test included
        try autoreleasepool {
            _ = try XCTUnwrap(
                factory.getExternalAssetBalanceProvider(for: accountId, chainAsset: chain.nativePoolsChainAsset)
            )

            XCTAssertEqual(serviceFactory.services.first?.setupCount, 1)
        }

        let service = try XCTUnwrap(serviceFactory.services.first)

        // then
        wait(for: [service.throttled], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(service.stopSyncUpCount, 0)
    }
}

private extension ExternalBalanceLocalSubscriptionFactoryTests {
    func makeFactory(with serviceFactory: SyncServiceFactorySpy) -> ExternalBalanceLocalSubscriptionFactory {
        ExternalBalanceLocalSubscriptionFactory(
            serviceFactories: [serviceFactory],
            chainRegistry: MockChainRegistryProtocol(),
            storageFacade: SubstrateStorageTestFacade(),
            // a Cuckoo mock records its calls with their arguments and would keep every source alive
            eventCenter: EventCenter(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )
    }
}

private final class SyncServiceFactorySpy: ExternalAssetBalanceServiceFactoryProtocol {
    private(set) var requestedChainAssets: [ChainAsset] = []
    private(set) var services: [SyncServiceSpy] = []

    func createAutomaticSyncServices(
        for chainAsset: ChainAsset,
        accountId _: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol] {
        let service = SyncServiceSpy()

        requestedChainAssets.append(chainAsset)
        services.append(service)

        return [service]
    }

    func createPollingSyncServices(
        for _: ChainAsset,
        accountId _: AccountId
    ) -> [ExternalBalanceSyncServiceProtocol] {
        []
    }
}

private final class SyncServiceSpy: SyncServiceProtocol, ApplicationServiceProtocol {
    private(set) var setupCount = 0
    private(set) var stopSyncUpCount = 0

    let throttled = XCTestExpectation(description: "Service stopped through throttle")

    func getIsSyncing() -> Bool { false }

    func getIsActive() -> Bool { true }

    func syncUp(afterDelay _: TimeInterval, ignoreIfSyncing _: Bool) {}

    func stopSyncUp() {
        stopSyncUpCount += 1
    }

    func setup() {
        setupCount += 1
    }

    func throttle() {
        throttled.fulfill()
    }
}
