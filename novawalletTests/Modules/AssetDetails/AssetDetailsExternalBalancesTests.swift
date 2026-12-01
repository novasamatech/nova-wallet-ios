import XCTest
@testable import novawallet
import Cuckoo
import Foundation_iOS
import Keystore_iOS
import Operation_iOS

/// The token page decides what is synced on top of the balance from the chain it was opened with. The pool
/// stake is not synced in light sync, so a page opened then has to notice when its network gets to full sync.
/// It watches the network only while it is shown: the registry keeps a subscriber until it is told to drop it.
final class AssetDetailsExternalBalancesTests: XCTestCase {
    func testPoolStakeIsSubscribedOnceNetworkOfOpenPageGetsToFullSync() {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let chainAssetId = openedWith.nativePoolsChainAsset.chainAssetId
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: openedWith.nativePoolsChainAsset, chainRegistry, factory)

        interactor.setupExternalBalanceSubscription()
        interactor.becomeActive()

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
        interactor.becomeActive()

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
        interactor.becomeActive()
        interactor.becomeInactive()

        // then
        XCTAssertEqual(factory.requested, [chain.nativePoolsChainAsset.chainAssetId])
        XCTAssertEqual(chainRegistry.subscriptions, 0)
        XCTAssertEqual(chainRegistry.unsubscriptions, 0)
    }

    func testPageClosedBeforeFullSyncStopsWatchingItsNetwork() {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: openedWith.nativePoolsChainAsset, chainRegistry, factory)

        interactor.setupExternalBalanceSubscription()
        interactor.becomeActive()

        XCTAssertEqual(chainRegistry.subscribers, 1)

        // when
        interactor.becomeInactive()

        // then
        XCTAssertEqual(chainRegistry.subscribers, 0)

        chainRegistry.send(.update(newItem: openedWith.updatingSyncMode(for: .full)))

        XCTAssertTrue(factory.requested.isEmpty)
    }

    // the page is covered by another screen and shown again: it goes on watching and misses nothing, since a
    // subscriber is handed the current chains
    func testPageShownAgainNoticesFullSyncReachedInTheMeantime() {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let chainRegistry = ChainUpdatesRegistry()
        let factory = RecordingExternalBalancesFactory()
        let interactor = makeInteractor(for: openedWith.nativePoolsChainAsset, chainRegistry, factory)

        interactor.setupExternalBalanceSubscription()
        interactor.becomeActive()
        interactor.becomeInactive()

        // when
        chainRegistry.currentChain = openedWith.updatingSyncMode(for: .full)
        interactor.becomeActive()

        // then
        XCTAssertEqual(factory.requested, [openedWith.nativePoolsChainAsset.chainAssetId])
        XCTAssertEqual(chainRegistry.subscribers, 0)

        // and there is nothing left to watch for
        interactor.becomeInactive()
        interactor.becomeActive()

        XCTAssertEqual(chainRegistry.subscriptions, 2)
    }

    func testPageTellsPresenterWhenItIsShownAndWhenItGoesAway() {
        // given
        let presenter = ActivityRecordingPresenter()
        let page = AssetDetailsViewController(
            chartViewProvider: ChartProviderStub(),
            presenter: presenter,
            localizableManager: LocalizationManager.shared
        )

        page.loadViewIfNeeded()

        XCTAssertEqual(presenter.activity, [])

        // when
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()

        page.beginAppearanceTransition(false, animated: false)
        page.endAppearanceTransition()

        // then
        XCTAssertEqual(presenter.activity, [true, false])
    }

    func testPresenterTellsInteractorWhenPageIsShownAndWhenItGoesAway() {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let interactor = ActivityRecordingInteractor()
        let presenter = AssetDetailsPresenter(
            interactor: interactor,
            localizableManager: LocalizationManager.shared,
            chainAsset: chainAsset,
            selectedAccount: AccountGenerator.generateMetaAccount(generatingChainAccounts: 0),
            ahmViewModelFactory: AHMInfoViewModelFactory(),
            viewModelFactory: UnusedViewModelFactory(),
            wireframe: AssetDetailsWireframe(
                operationState: AssetOperationState(
                    assetListObservable: AssetListModelObservable(state: .init(value: .init())),
                    swapCompletionClosure: nil
                ),
                swapState: UnusedSwapState()
            ),
            logger: nil
        )

        // when
        presenter.becomeActive()
        presenter.becomeInactive()

        // then
        XCTAssertEqual(interactor.activity, [true, false])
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

    /// The chain a new subscriber is handed at once, the way the registry hands over the chains it has
    var currentChain: ChainModel?

    /// How many subscribers the registry keeps at the moment
    var subscribers: Int { updateClosure == nil ? 0 : 1 }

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

                if let currentChain = self?.currentChain {
                    closure([.insert(newItem: currentChain)])
                }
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

/// Keeps what the presenter told about the page: shown (true) or gone (false)
private final class ActivityRecordingInteractor: AssetDetailsInteractorInputProtocol {
    private(set) var activity: [Bool] = []

    func setup() {}

    func becomeActive() {
        activity.append(true)
    }

    func becomeInactive() {
        activity.append(false)
    }

    func closeAHMAlert() {}
}

/// Keeps what the view told about the page: shown (true) or gone (false)
private final class ActivityRecordingPresenter: AssetDetailsPresenterProtocol {
    private(set) var activity: [Bool] = []

    func setup() {}

    func becomeActive() {
        activity.append(true)
    }

    func becomeInactive() {
        activity.append(false)
    }

    func handleSend() {}

    func handleReceive() {}

    func handleBuySell() {}

    func handleLocks() {}

    func handleSwap() {}

    func handleAHMAlertClose() {}

    func handleAHMAlertAction() {}

    func handleAHMAlertLearnMore() {}
}

private final class ChartProviderStub: UIViewController, AssetPriceChartViewProviderProtocol {
    func getProposedHeight() -> CGFloat { 0 }
}

// The parts of the token page that these tests do not start

private struct UnusedViewModelFactory: AssetDetailsViewModelFactoryProtocol {
    func amountFormatter(
        assetDisplayInfo _: AssetBalanceDisplayInfo,
        shouldDisplayFullInteger _: Bool
    ) -> LocalizableResource<TokenFormatter> {
        fatalError("Unused in this test")
    }

    func priceFormatter(
        priceId _: Int?,
        shouldDisplayFullInteger _: Bool
    ) -> LocalizableResource<TokenFormatter> {
        fatalError("Unused in this test")
    }

    func createBalanceViewModel(params _: AssetDetailsBalanceModelParams) -> AssetDetailsBalanceModel {
        fatalError("Unused in this test")
    }

    func createAssetDetailsModel(chainAsset _: ChainAsset) -> AssetDetailsModel {
        fatalError("Unused in this test")
    }
}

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
