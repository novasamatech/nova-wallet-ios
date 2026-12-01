import XCTest
@testable import novawallet
import Foundation_iOS
import Operation_iOS

/// The history does not wait for the runtime, so the filter that hides transfers of pool accounts may be built
/// without it. These tests cover what makes that safe: the filter is rebuilt when the runtime gets known and
/// is applied to the operations that are already shown.
final class TransactionHistoryRuntimeFilterTests: XCTestCase {
    func testLocalFilterIsRebuiltWhenRuntimeGetsKnown() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let runtime = try PoolsRegistryStateHolder(chain: chainAsset.chain, runtime: .notBuilt)
        let eventCenter = EventCenter()
        let presenter = LocalFilterRecordingPresenter()
        let interactor = makeInteractor(for: chainAsset, runtime: runtime, eventCenter: eventCenter)
        interactor.presenter = presenter

        let builtWithoutRuntime = presenter.expectLocalFilter()
        interactor.setup()
        wait(for: [builtWithoutRuntime], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(presenter.hidesPoolAccounts, false)

        // when
        try runtime.set(.ready(.withPools))

        let rebuilt = presenter.expectLocalFilter()
        eventCenter.notify(with: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))

        // then
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(presenter.hidesPoolAccounts, true)
    }

    // A history opened while its network was in light sync keeps that chain. The network gets to full sync
    // for another reason, its runtime gets built, and the filter must follow.
    func testLocalFilterIsRebuiltWhenChainOfOpenHistoryGetsToFullSync() throws {
        // given
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)
        let chainAsset = openedWith.nativePoolsChainAsset
        let registryState = try PoolsRegistryStateHolder(chain: openedWith, runtime: .missing)
        let eventCenter = EventCenter()
        let presenter = LocalFilterRecordingPresenter()
        let interactor = makeInteractor(for: chainAsset, runtime: registryState, eventCenter: eventCenter)
        interactor.presenter = presenter

        let builtInLightSync = presenter.expectLocalFilter()
        interactor.setup()
        wait(for: [builtInLightSync], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(presenter.hidesPoolAccounts, false)

        // when
        registryState.chain = openedWith.updatingSyncMode(for: .full)
        try registryState.set(.ready(.withPools))

        let rebuilt = presenter.expectLocalFilter()
        eventCenter.notify(with: RuntimeCoderCreated(chainId: openedWith.chainId))

        // then
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(presenter.hidesPoolAccounts, true)
    }

    func testRuntimeOfAnotherChainDoesNotRebuildLocalFilter() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let runtime = try PoolsRegistryStateHolder(chain: chainAsset.chain, runtime: .notBuilt)
        let eventCenter = EventCenter()
        let presenter = LocalFilterRecordingPresenter()
        let interactor = makeInteractor(for: chainAsset, runtime: runtime, eventCenter: eventCenter)
        interactor.presenter = presenter

        let built = presenter.expectLocalFilter()
        interactor.setup()
        wait(for: [built], timeout: Constants.defaultExpectationDuration)

        // when
        let rebuilt = presenter.expectLocalFilter()
        rebuilt.isInverted = true
        eventCenter.notify(with: RuntimeCoderCreated(chainId: "other"))

        // then
        wait(for: [rebuilt], timeout: Constants.defaultExpectationDuration)
    }

    func testRebuiltFilterIsAppliedToShownOperations() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let poolAccountPrefix = Data([0x6D, 0x6F, 0x64, 0x6C])
        let poolPayout = try makeTransfer(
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

private extension TransactionHistoryRuntimeFilterTests {
    func makeInteractor(
        for chainAsset: ChainAsset,
        runtime: PoolsRegistryStateHolder,
        eventCenter: EventCenterProtocol
    ) -> TransactionHistoryInteractor {
        let chainRegistry = MockChainRegistryProtocol().applyingPools(runtime)
        let operationQueue = OperationQueue()

        let localFilterFactory = TransactionHistoryLocalFilterFactory.createFromKnownProviders(
            for: chainAsset,
            chainRegistry: chainRegistry,
            poolsRuntimeFactory: PoolsRuntimeOperationFactory(chainRegistry: chainRegistry, logger: Logger.shared),
            operationQueue: operationQueue,
            logger: Logger.shared
        )

        return TransactionHistoryInteractor(
            accountId: AccountId.random(of: 32)!,
            chainAsset: chainAsset,
            metaAccount: AccountGenerator.generateMetaAccount(generatingChainAccounts: 0),
            fetcherFactory: NoHistoryFetcherFactory(),
            chainRegistry: chainRegistry,
            localFilterFactory: localFilterFactory,
            eventCenter: eventCenter,
            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
            currencyManager: CurrencyManagerStub(),
            ahmInfoFactory: NoAHMInfoFactory(),
            operationQueue: operationQueue,
            pageSize: 10
        )
    }

    func makeTransfer(from sender: AccountId, chainAsset: ChainAsset) throws -> TransactionHistoryItem {
        let hash = Data.random(of: 32)!.toHexWithPrefix()
        let source = TransactionHistoryItemSource.substrate

        return try TransactionHistoryItem(
            identifier: TransactionHistoryItem.createIdentifier(from: hash, source: source),
            source: source,
            chainId: chainAsset.chain.chainId,
            assetId: chainAsset.asset.assetId,
            sender: sender.toAddress(using: chainAsset.chain.chainFormat),
            receiver: AccountId.random(of: 32)!.toAddress(using: chainAsset.chain.chainFormat),
            amountInPlank: "100",
            status: .success,
            txHash: hash,
            timestamp: 0,
            fee: nil,
            feeAssetId: nil,
            blockNumber: 100,
            txIndex: 0,
            callPath: .transfer,
            call: nil,
            swap: nil
        )
    }
}

private final class LocalFilterRecordingPresenter: TransactionHistoryInteractorOutputProtocol {
    private var localFilterReceived: XCTestExpectation?
    private(set) var hidesPoolAccounts: Bool?

    func expectLocalFilter() -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Local filter received")
        localFilterReceived = expectation

        return expectation
    }

    func didReceive(localFilter: TransactionHistoryLocalFilterProtocol) {
        let innerFilters = (localFilter as? TransactionHistoryAndPredicate)?.innerFilters ?? []
        hidesPoolAccounts = innerFilters.contains { $0 is TransactionHistoryAccountPrefixFilter }

        let expectation = localFilterReceived
        localFilterReceived = nil
        expectation?.fulfill()
    }

    func didReceive(ahmFullInfo _: AHMFullInfo) {}

    func didReceive(error: TransactionHistoryError) {
        XCTFail("Unexpected error: \(error)")
    }

    func didReceive(changes _: [DataProviderChange<TransactionHistoryItem>]) {}

    func didReceive(priceCalculator _: TokenPriceCalculatorProtocol) {}

    func didReceiveFetchingState(isComplete _: Bool) {}
}

private struct NoHistoryFetcherFactory: TransactionHistoryFetcherFactoryProtocol {
    func createFetcher(
        for _: AccountId,
        chainAsset _: ChainAsset,
        pageSize _: Int,
        filter _: WalletHistoryFilter
    ) throws -> TransactionHistoryFetching? {
        nil
    }
}

private struct NoAHMInfoFactory: AHMFullInfoFactoryProtocol {
    func fetch(by _: ChainModel.Id) -> CompoundOperationWrapper<AHMFullInfo?> {
        .createWithResult(nil)
    }
}

/// Keeps which operations the presenter asked to show, in the order of its reloads
private final class ShownOperationsRecordingFactory: TransactionHistoryViewModelFactoryProtocol {
    private(set) var shownOperations: [[String]] = []

    func createItemFromData(
        _: TransactionHistoryItem,
        priceCalculator _: TokenPriceCalculatorProtocol?,
        address _: AccountAddress,
        locale _: Locale
    ) -> TransactionItemViewModel? {
        nil
    }

    func createGroupModel(
        _ data: [TransactionHistoryItem],
        priceCalculator _: TokenPriceCalculatorProtocol?,
        address _: AccountAddress,
        ahmInfo _: AHMFullInfo?,
        locale _: Locale
    ) -> [TransactionHistorySectionModel] {
        shownOperations.append(data.map(\.identifier))

        return []
    }

    func formatHeader(date _: Date, locale _: Locale) -> String { "" }
}

private final class HistoryViewSpy: UIViewController, TransactionHistoryViewProtocol {
    weak var delegate: DraggableDelegate?

    var draggableView: UIView { view }

    var scrollPanRecognizer: UIPanGestureRecognizer? { nil }

    func startLoading() {}

    func stopLoading() {}

    func didReceive(viewModel _: [TransactionHistorySectionModel]) {}

    func set(dragableState _: DraggableState, animated _: Bool) {}

    func set(contentInsets _: UIEdgeInsets, for _: DraggableState) {}

    func canDrag(from _: DraggableState) -> Bool { false }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame _: CGRect) {}
}

private final class HistoryInteractorDummy: TransactionHistoryInteractorInputProtocol {
    func setup() {}

    func set(filter _: WalletHistoryFilter) {}

    func retryLocalFilter() {}

    func remakeSubscriptions() {}

    func loadNext() {}
}

private final class HistoryWireframeDummy: TransactionHistoryWireframeProtocol {
    func showFilter(
        from _: TransactionHistoryViewProtocol,
        filter _: WalletHistoryFilter,
        delegate _: TransactionHistoryFilterEditingDelegate?
    ) {}

    func showOperationDetails(from _: TransactionHistoryViewProtocol, operation _: TransactionHistoryItem) {}

    func showAssetDetails(from _: TransactionHistoryViewProtocol?, chainAsset _: ChainAsset) {}

    func closeTopModal(from _: TransactionHistoryViewProtocol) {}
}
