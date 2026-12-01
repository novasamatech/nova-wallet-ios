import XCTest
@testable import novawallet
import Cuckoo
import Keystore_iOS
import Operation_iOS

/// The token page decides what is synced on top of the balance from the chain it was opened with. The pool
/// stake is not synced in light sync, so a page opened then has to notice when its network gets to full sync.
final class AssetDetailsExternalBalancesTests: XCTestCase {
    func testPoolStakeIsSubscribedOnceNetworkOfOpenPageGetsToFullSync() {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let chainAssetId = openedWith.nativePoolsChainAsset.chainAssetId
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: openedWith.nativePoolsChainAsset, chainRegistry, factory)

        interactor.setupExternalBalanceSubscription()

        XCTAssertTrue(factory.requested.isEmpty)
        XCTAssertEqual(chainRegistry.subscriptions, 1)

        // when
        chainRegistry.send(.update(newItem: openedWith))

        XCTAssertTrue(factory.requested.isEmpty)

        chainRegistry.send(.update(newItem: openedWith.updatingSyncMode(for: .full)))

        // then
        XCTAssertEqual(factory.requested, [chainAssetId])
        XCTAssertEqual(factory.requestedChainAssets.map(\.externalBalanceSources), [.nominationPools])
        XCTAssertEqual(chainRegistry.unsubscriptions, 1)
    }

    func testCrowdloanSubscriptionIsRenewedWithPoolStakeOnFullSync() {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light, hasCrowdloans: true)
        let chainAssetId = openedWith.nativePoolsChainAsset.chainAssetId
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: openedWith.nativePoolsChainAsset, chainRegistry, factory)

        interactor.setupExternalBalanceSubscription()

        // when
        chainRegistry.send(.update(newItem: openedWith.updatingSyncMode(for: .full)))

        // then
        XCTAssertEqual(factory.requested, [chainAssetId, chainAssetId])
        XCTAssertEqual(
            factory.requestedChainAssets.map(\.externalBalanceSources),
            [.crowdloans, [.crowdloans, .nominationPools]]
        )
    }

    func testPageOpenedInFullSyncDoesNotWatchItsNetwork() {
        // given
        let chain = ChainModelGenerator.generatePoolsChain()
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: chain.nativePoolsChainAsset, chainRegistry, factory)

        // when
        interactor.setupExternalBalanceSubscription()

        // then
        XCTAssertEqual(factory.requested, [chain.nativePoolsChainAsset.chainAssetId])
        XCTAssertEqual(chainRegistry.subscriptions, 0)
    }
}

private extension AssetDetailsExternalBalancesTests {
    func makeInteractor(
        for chainAsset: ChainAsset,
        _ chainRegistry: ChainUpdatesRegistry,
        _ externalBalancesFactory: ExternalBalanceLocalSubscriptionFactoryProtocol
    ) -> AssetDetailsInteractor {
        AssetDetailsInteractor(
            chainRegistry: chainRegistry.mock,
            ahmInfoFactory: UnusedAHMInfoFactory(),
            settingsManager: InMemorySettingsManager(),
            selectedMetaAccount: AccountGenerator.generateMetaAccount(generatingChainAccounts: 0),
            chainAsset: chainAsset,
            rampProvider: UnusedRampProvider(),
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryStub(),
            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
            externalBalancesSubscriptionFactory: externalBalancesFactory,
            swapState: UnusedSwapState(),
            operationQueue: OperationQueue(),
            currencyManager: CurrencyManagerStub()
        )
    }
}

/// A registry that hands chain updates to its subscriber when the test says so
private final class ChainUpdatesRegistry {
    let mock = MockChainRegistryProtocol()

    private(set) var subscriptions = 0
    private(set) var unsubscriptions = 0
    private var updateClosure: (([DataProviderChange<ChainModel>]) -> Void)?

    init() {
        stub(mock) { stub in
            stub.chainsSubscribe(
                any(),
                runningInQueue: any(),
                filterStrategy: any(),
                updateClosure: any()
            ).then { [weak self] _, _, _, closure in
                self?.subscriptions += 1
                self?.updateClosure = closure
            }

            stub.chainsUnsubscribe(any()).then { [weak self] _ in
                self?.unsubscriptions += 1
                self?.updateClosure = nil
            }
        }
    }

    func send(_ change: DataProviderChange<ChainModel>) {
        updateClosure?([change])
    }
}

// The parts of the token page that these tests do not start

private struct UnusedAHMInfoFactory: AHMFullInfoFactoryProtocol {
    func fetch(by _: ChainModel.Id) -> CompoundOperationWrapper<AHMFullInfo?> {
        .createWithResult(nil)
    }
}

private final class UnusedRampProvider: RampProviderProtocol {
    func with(appName _: String) -> Self { self }

    func with(logoUrl _: URL) -> Self { self }

    func with(colorCode _: String) -> Self { self }

    func with(callbackUrl _: URL) -> Self { self }

    func buildRampActions(for _: ChainAsset, accountId _: AccountId) -> [RampAction] { [] }

    func buildRampHooks(
        for _: RampAction,
        using _: OffRampHookParams,
        for _: RampHookDelegate
    ) -> [RampHook] {
        []
    }
}

private struct UnusedSwapState: SwapTokensFlowStateProtocol {
    var assetListObservable: AssetListModelObservable { fatalError("Unused in this test") }

    var priceStore: AssetExchangePriceStoring { fatalError("Unused in this test") }

    var generalLocalSubscriptionFactory: GeneralStorageSubscriptionFactoryProtocol {
        fatalError("Unused in this test")
    }

    func setupAssetExchangeService() -> AssetsExchangeServiceProtocol { fatalError("Unused in this test") }

    func setupWalletDelayedCallExecProvider() -> WalletDelayedExecutionProviding {
        fatalError("Unused in this test")
    }
}
