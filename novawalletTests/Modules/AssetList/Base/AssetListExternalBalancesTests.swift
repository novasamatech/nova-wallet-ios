import XCTest
@testable import novawallet
import Operation_iOS

final class AssetListExternalBalancesTests: XCTestCase {
    func testNativeTokenIsSubscribedWithoutStakingConfig() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(externalBalancesFactory: factory)

        // when
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: chain)])

        // then
        XCTAssertEqual(factory.requested, [chain.nativePoolsChainAsset.chainAssetId])
    }

    func testTokenIsSubscribedOnceRuntimeSyncStarts() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(externalBalancesFactory: factory)

        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: chain)])
        XCTAssertTrue(factory.requested.isEmpty)

        // when
        interactor.applyChanges(
            allChanges: [],
            enabledChainChanges: [.update(newItem: chain.updatingSyncMode(for: .full))]
        )

        // then
        XCTAssertEqual(factory.requested, [chain.nativePoolsChainAsset.chainAssetId])
    }

    // A provider keeps the services it was created with: the crowdloan sync alone while the chain is in light
    // sync, so the token needs a new provider once its pool stake can be synced as well
    func testTrackedTokenIsSubscribedAgainOncePoolSyncBecomesPossible() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain(syncMode: .light, hasCrowdloans: true)
        let chainAssetId = chain.nativePoolsChainAsset.chainAssetId
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(externalBalancesFactory: factory)

        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: chain)])
        XCTAssertEqual(factory.requestedChainAssets.map(\.externalBalanceSources), [.crowdloans])

        // when
        let fullSyncChain = chain.updatingSyncMode(for: .full)
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.update(newItem: fullSyncChain)])
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.update(newItem: fullSyncChain)])

        // then
        XCTAssertEqual(factory.requested, [chainAssetId, chainAssetId])
        XCTAssertEqual(
            factory.requestedChainAssets.map(\.externalBalanceSources),
            [.crowdloans, [.crowdloans, .nominationPools]]
        )
    }

    // On the base the token of such a chain was tracked for crowdloans only, so a config change of them changed
    // the tracked tokens. Now the token is tracked for its pool stake anyway, and the change must still be seen.
    func testTrackedTokenIsSubscribedAgainWhenCrowdloansAppearInConfig() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain()
        let chainAssetId = chain.nativePoolsChainAsset.chainAssetId
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(externalBalancesFactory: factory)

        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: chain)])

        // when
        let chainWithCrowdloans = ChainModelGenerator.generatePoolsChain(chainId: chain.chainId, hasCrowdloans: true)
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.update(newItem: chainWithCrowdloans)])
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.update(newItem: chainWithCrowdloans)])

        // then
        XCTAssertEqual(factory.requested, [chainAssetId, chainAssetId])
        XCTAssertEqual(
            factory.requestedChainAssets.map(\.externalBalanceSources),
            [.nominationPools, [.nominationPools, .crowdloans]]
        )
    }

    func testChangeOfTrackedTokensLeavesOtherSubscriptionsAndBalancesAlone() {
        // given
        let kept = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let removed = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(externalBalancesFactory: factory)
        let builder = ExternalBalancesRecordingBuilder()
        interactor.baseBuilder = builder

        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: kept.chain)])
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: removed.chain)])

        XCTAssertEqual(factory.requested, [kept.chainAssetId, removed.chainAssetId])

        let keptBalance = receiveBalance(for: kept, in: interactor, builder: builder)
        let removedBalance = receiveBalance(for: removed, in: interactor, builder: builder)

        // when
        let dropped = expectation(description: "Pool stake of the removed token dropped")
        builder.onRebuild = dropped
        interactor.applyChanges(
            allChanges: [],
            enabledChainChanges: [.delete(deletedIdentifier: removed.chain.chainId)]
        )

        // then
        wait(for: [dropped], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(builder.receivedBalances, [kept.chainAssetId: [keptBalance]])
        XCTAssertEqual(factory.requested, [kept.chainAssetId, removed.chainAssetId])

        // a late change of the removed token is ignored
        builder.onRebuild = nil
        interactor.handleExternalAssetBalances(
            result: .success([.update(newItem: removedBalance)]),
            accountId: removedBalance.accountId,
            chainAsset: removed
        )
        _ = receiveBalance(for: kept, in: interactor, builder: builder, identifier: keptBalance.identifier)
        XCTAssertEqual(builder.receivedBalances?.keys.map { $0 }, [kept.chainAssetId])
    }

    func testBalancesAreDroppedWithTheLastTrackedToken() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain()
        let chainAsset = chain.nativePoolsChainAsset
        let interactor = makeInteractor(externalBalancesFactory: RecordingExternalBalancesFactory())
        let builder = ExternalBalancesRecordingBuilder()
        interactor.baseBuilder = builder

        interactor.applyChanges(allChanges: [], enabledChainChanges: [.insert(newItem: chain)])

        let balance = receiveBalance(for: chainAsset, in: interactor, builder: builder)
        XCTAssertEqual(builder.receivedBalances, [chainAsset.chainAssetId: [balance]])

        // when
        let dropped = expectation(description: "Pool stake dropped")
        builder.onRebuild = dropped
        interactor.applyChanges(allChanges: [], enabledChainChanges: [.delete(deletedIdentifier: chain.chainId)])

        // then
        wait(for: [dropped], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(builder.receivedBalances, [:])
    }
}

private extension AssetListExternalBalancesTests {
    /// Delivers a pool stake of the token as its provider would and waits until the list model has it
    func receiveBalance(
        for chainAsset: ChainAsset,
        in interactor: AssetListBaseInteractor,
        builder: ExternalBalancesRecordingBuilder,
        identifier: String = UUID().uuidString
    ) -> ExternalAssetBalance {
        let accountId = interactor.selectedWalletSettings.value.fetch(
            for: chainAsset.chain.accountRequest()
        )!.accountId

        let balance = ExternalAssetBalance(
            identifier: identifier,
            chainAssetId: chainAsset.chainAssetId,
            accountId: accountId,
            amount: 100,
            type: .nominationPools,
            subtype: nil,
            param: nil
        )

        let shown = expectation(description: "Pool stake shown")
        builder.onRebuild = shown
        interactor.handleExternalAssetBalances(
            result: .success([.insert(newItem: balance)]),
            accountId: accountId,
            chainAsset: chainAsset
        )
        wait(for: [shown], timeout: Constants.defaultExpectationDuration)

        return balance
    }

    func makeInteractor(
        externalBalancesFactory: ExternalBalanceLocalSubscriptionFactoryProtocol
    ) -> AssetListBaseInteractor {
        AssetListInteractorTestSetup.makeInteractor(
            provider: AssetListDefaultsStub(cached: .empty, remote: .success(.empty)),
            externalBalancesFactory: externalBalancesFactory
        )
    }
}

private final class ExternalBalancesRecordingBuilder: AssetListBaseBuilder {
    var onRebuild: XCTestExpectation?
    private(set) var receivedBalances: [ChainAssetId: [ExternalAssetBalance]]?

    init() {
        super.init(
            workingQueue: DispatchQueue(label: "io.novawallet.tests.asset.list.builder"),
            callbackQueue: .main,
            rebuildPeriod: 0
        )
    }

    override func rebuildModel() {
        receivedBalances = try? externalBalancesResult?.get()

        let expectation = onRebuild
        onRebuild = nil
        expectation?.fulfill()
    }
}
