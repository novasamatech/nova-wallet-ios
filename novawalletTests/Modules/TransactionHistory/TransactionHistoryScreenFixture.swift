import XCTest
@testable import novawallet
import Foundation_iOS
import Operation_iOS

/// An open history of a token: the real interactor, presenter, fetchers, filters and local storage, against
/// the stubbed history source (`HistorySourceStubURLProtocol`, registered by the test) and a registry whose
/// chain and runtime a test can change.
final class TransactionHistoryScreenFixture {
    let chainAsset: ChainAsset
    let accountId: AccountId
    let address: AccountAddress
    let registryState: PoolsRegistryStateHolder
    let eventCenter = EventCenter()
    let logger = RecordingLogger()
    let shown = ShownOperationsRecordingFactory()
    let view = HistoryViewSpy()
    let output = HistoryOutputRelay()
    let fetcherFactory: CountingHistoryFetcherFactory
    let poolOperationsMode: PoolOperationsHistoryMode
    let interactor: TransactionHistoryInteractor
    let presenter: TransactionHistoryPresenter

    init(
        chainAsset: ChainAsset,
        registryState: PoolsRegistryStateHolder,
        accountId: AccountId = AccountId.random(of: 32)!,
        storageFacade: StorageFacadeProtocol = SubstrateStorageTestFacade(),
        pageSize: Int = 10
    ) throws {
        self.chainAsset = chainAsset
        self.accountId = accountId
        self.registryState = registryState
        address = try accountId.toAddress(using: chainAsset.chain.chainFormat)

        let chainRegistry = MockChainRegistryProtocol().applyingPools(registryState)
        let operationQueue = OperationQueue()
        let poolsRuntimeFactory = PoolsRuntimeOperationFactory(chainRegistry: chainRegistry, logger: logger)

        poolOperationsMode = PoolOperationsHistoryMode(chainName: chainAsset.chain.name, logger: logger)

        fetcherFactory = CountingHistoryFetcherFactory(
            factory: TransactionHistoryFetcherFactory(
                remoteHistoryFacade: AssetHistoryFacade(poolRewardsPolicy: poolOperationsMode),
                providerFactory: TransactionLocalSubscriptionFactory(
                    storageFacade: storageFacade,
                    operationQueue: operationQueue,
                    logger: nil
                ),
                repositoryFactory: SubstrateRepositoryFactory(storageFacade: storageFacade),
                operationQueue: operationQueue
            )
        )

        let localFilterFactory = TransactionHistoryLocalFilterFactory.createFromKnownProviders(
            for: chainAsset,
            chainRegistry: chainRegistry,
            poolFiltersProvider: PoolStakingHistoryFiltersProvider(
                chainAsset: chainAsset,
                poolsRuntimeFactory: poolsRuntimeFactory,
                poolOperationsMode: poolOperationsMode
            ),
            operationQueue: operationQueue,
            logger: logger
        )

        interactor = TransactionHistoryInteractor(
            accountId: accountId,
            chainAsset: chainAsset,
            metaAccount: AccountGenerator.generateMetaAccount(generatingChainAccounts: 0),
            fetcherFactory: fetcherFactory,
            chainRegistry: chainRegistry,
            localFilterFactory: localFilterFactory,
            poolsRuntimeFactory: poolsRuntimeFactory,
            poolOperationsMode: poolOperationsMode,
            eventCenter: eventCenter,
            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
            currencyManager: CurrencyManagerStub(),
            ahmInfoFactory: NoAHMInfoFactory(),
            operationQueue: operationQueue,
            pageSize: pageSize,
            logger: logger
        )

        presenter = TransactionHistoryPresenter(
            address: address,
            interactor: interactor,
            wireframe: HistoryWireframeDummy(),
            viewModelFactory: shown,
            localizationManager: LocalizationManager.shared,
            logger: logger
        )

        presenter.view = view
        output.presenter = presenter
        interactor.presenter = output
    }

    func open() {
        presenter.setup()
    }

    /// The runtime of the token's network got built or upgraded
    func notifyRuntimeReady() {
        eventCenter.notify(with: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))
    }
}

/// History elements the way a history source sends them
enum HistorySourceNode {
    /// An account of a pool of the Westend fixture runtime: "modl", the pallet id, the account type, the pool
    static func poolAccountId(poolId: UInt8 = 1) -> AccountId {
        var accountId = Data("modlpy/nopls".utf8) + Data([0, poolId])
        accountId.append(Data(repeating: 0, count: 32 - accountId.count))

        return accountId
    }

    static func transfer(
        identifier: String,
        from sender: AccountAddress,
        to receiver: AccountAddress,
        block: Int
    ) -> String {
        let transfer = #"{"amount":"100","to":"\#(receiver)","from":"\#(sender)","fee":"1","eventIdx":1,"success":true}"#

        return element(identifier: identifier, address: receiver, block: block, content: #""transfer":\#(transfer)"#)
    }

    /// The field of a history element that holds a pool reward: a query that names it asks for pool rewards
    static let poolRewardField = "poolReward"

    /// How a query asks for pool rewards, for other rewards and for transfers
    static let poolRewardsCondition = "poolReward: { isNull: false }"
    static let rewardsCondition = "reward: { isNull: false }"
    static let transfersCondition = "transfer: { isNull: false }"

    static func poolReward(identifier: String, address: AccountAddress, block: Int) -> String {
        let reward = #"{"eventIdx":2,"amount":"100","isReward":true,"poolId":1}"#

        return element(identifier: identifier, address: address, block: block, content: #""poolReward":\#(reward)"#)
    }

    /// The identifier an operation made of the element has in the list
    static func operationId(_ identifier: String) -> String {
        TransactionHistoryItem.createIdentifier(from: identifier, source: .substrate)
    }

    // every element of a production source carries the hash of its extrinsic, pool rewards included
    private static func element(identifier: String, address: AccountAddress, block: Int, content: String) -> String {
        let hash = Data(repeating: UInt8(block % 256), count: 32).toHexWithPrefix()

        return #"{"id":"\#(identifier)","blockNumber":\#(block),"extrinsicIdx":1,"extrinsicHash":"\#(hash)","# +
            #""timestamp":"\#(1_700_000_000 + block)","address":"\#(address)",\#(content)}"#
    }
}

/// What the account of the histories in these tests got, as its source has it: a payout of a pool (the
/// transfer from the pool's account and, for a query with pool rewards, the reward) and an older transfer
/// from another account.
struct HistoryPayout {
    /// The identifiers the operations have in the list
    static let transferId = HistorySourceNode.operationId("100-1")
    static let rewardId = HistorySourceNode.operationId("100-2")
    static let otherTransferId = HistorySourceNode.operationId("90-1")

    let transfer: String
    let reward: String
    let otherTransfer: String

    init(to address: AccountAddress, chainAsset: ChainAsset) throws {
        let chainFormat = chainAsset.chain.chainFormat
        let poolAddress = try HistorySourceNode.poolAccountId().toAddress(using: chainFormat)
        let otherAddress = try AccountId.random(of: 32)!.toAddress(using: chainFormat)

        transfer = HistorySourceNode.transfer(identifier: "100-1", from: poolAddress, to: address, block: 100)
        reward = HistorySourceNode.poolReward(identifier: "100-2", address: address, block: 100)
        otherTransfer = HistorySourceNode.transfer(identifier: "90-1", from: otherAddress, to: address, block: 90)
    }

    /// The operations a query gets: the kinds it asks for, and the reward only with pool rewards
    func nodes(for query: String) -> [String] {
        let rewards = query.contains(HistorySourceNode.poolRewardsCondition) ? [reward] : []
        let transfers = query.contains(HistorySourceNode.transfersCondition) ? [transfer, otherTransfer] : []

        return rewards + transfers
    }
}

extension XCTestCase {
    /// From the moment the payout got into the list, every state of the list had its transfer or its reward
    func assertPayoutWasNeverMissing(
        in shownOperations: [Set<String>],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let payout: Set<String> = [HistoryPayout.transferId, HistoryPayout.rewardId]
        let sinceListed = shownOperations.drop { $0.isDisjoint(with: payout) }

        XCTAssertFalse(sinceListed.isEmpty, file: file, line: line)
        XCTAssertTrue(sinceListed.allSatisfy { !$0.isDisjoint(with: payout) }, file: file, line: line)
    }

    /// No state of the list had the payout both as a reward and as a transfer
    func assertPayoutWasNeverListedTwice(
        in shownOperations: [Set<String>],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let payout: Set<String> = [HistoryPayout.transferId, HistoryPayout.rewardId]

        XCTAssertTrue(shownOperations.allSatisfy { !$0.isSuperset(of: payout) }, file: file, line: line)
    }
}

/// Lets a test hold the answers of the stubbed history source back, to look at what the list shows before
/// the source answers
final class HistorySourceGate {
    @Atomic(defaultValue: false) private var isClosed: Bool

    private let opened = DispatchSemaphore(value: 0)

    func close() {
        isClosed = true
    }

    /// Called by the source on the thread of a request
    func waitIfClosed() {
        if isClosed {
            opened.wait()
        }
    }

    /// Lets one held answer go, and every later one
    func open() {
        isClosed = false
        opened.signal()
    }
}

/// Passes everything to the presenter and lets a test wait for the filters the interactor builds
final class HistoryOutputRelay: TransactionHistoryInteractorOutputProtocol {
    weak var presenter: TransactionHistoryInteractorOutputProtocol?

    private var localFilterReceived: XCTestExpectation?
    private(set) var localFilters: [TransactionHistoryLocalFilterProtocol] = []
    private(set) var errors: [TransactionHistoryError] = []

    /// Whether the last built filters know the accounts of the pools
    var knowsPoolAccounts: Bool? {
        localFilters.last.map { filter in
            let innerFilters = (filter as? TransactionHistoryAndPredicate)?.innerFilters ?? []

            return innerFilters.contains { $0 is TransactionHistoryPoolTransfersFilter }
        }
    }

    func expectLocalFilter() -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Local filter received")
        localFilterReceived = expectation

        return expectation
    }

    func didReceive(localFilter: TransactionHistoryLocalFilterProtocol) {
        localFilters.append(localFilter)
        presenter?.didReceive(localFilter: localFilter)

        let expectation = localFilterReceived
        localFilterReceived = nil
        expectation?.fulfill()
    }

    func didReceive(ahmFullInfo: AHMFullInfo) {
        presenter?.didReceive(ahmFullInfo: ahmFullInfo)
    }

    func didReceive(error: TransactionHistoryError) {
        errors.append(error)
        presenter?.didReceive(error: error)
    }

    func didReceive(changes: [DataProviderChange<TransactionHistoryItem>]) {
        presenter?.didReceive(changes: changes)
    }

    func didReceiveHistoryRestart() {
        presenter?.didReceiveHistoryRestart()
    }

    func didReceiveFirstPageOfRestartedHistory() {
        presenter?.didReceiveFirstPageOfRestartedHistory()
    }

    func didReceive(priceCalculator: TokenPriceCalculatorProtocol) {
        presenter?.didReceive(priceCalculator: priceCalculator)
    }

    func didReceiveFetchingState(isComplete: Bool) {
        presenter?.didReceiveFetchingState(isComplete: isComplete)
    }
}

/// Counts how many times the history was requested from its first page: every such request makes a fetcher
final class CountingHistoryFetcherFactory: TransactionHistoryFetcherFactoryProtocol {
    let factory: TransactionHistoryFetcherFactoryProtocol?

    private(set) var createdFetchers = 0

    /// Without a factory the history has no fetcher at all
    init(factory: TransactionHistoryFetcherFactoryProtocol? = nil) {
        self.factory = factory
    }

    func createFetcher(
        for accountId: AccountId,
        chainAsset: ChainAsset,
        pageSize: Int,
        filter: WalletHistoryFilter
    ) throws -> TransactionHistoryFetching? {
        createdFetchers += 1

        return try factory?.createFetcher(for: accountId, chainAsset: chainAsset, pageSize: pageSize, filter: filter)
    }
}

/// Keeps which operations the presenter asked to show, in the order of its reloads
final class ShownOperationsRecordingFactory: TransactionHistoryViewModelFactoryProtocol {
    private(set) var shownOperations: [Set<String>] = []

    private var awaited: [(expectation: XCTestExpectation, matches: (Set<String>) -> Bool)] = []

    /// Fulfilled by the first reload, from now on, that shows the given operations and no other
    func expectShown(_ identifiers: Set<String>) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Shown: \(identifiers.sorted())")
        awaited.append((expectation, { $0 == identifiers }))

        return expectation
    }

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
        let shown = Set(data.map(\.identifier))
        shownOperations.append(shown)

        awaited.filter { $0.matches(shown) }.forEach { $0.expectation.fulfill() }
        awaited.removeAll { $0.matches(shown) }

        return []
    }

    func formatHeader(date _: Date, locale _: Locale) -> String { "" }
}

final class HistoryViewSpy: UIViewController, TransactionHistoryViewProtocol {
    weak var delegate: DraggableDelegate?

    private var loadingStopped: XCTestExpectation?

    var draggableView: UIView { view }

    var scrollPanRecognizer: UIPanGestureRecognizer? { nil }

    /// Fulfilled the next time a request of the history is over
    func expectLoadingStopped() -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Loading stopped")
        loadingStopped = expectation

        return expectation
    }

    func startLoading() {}

    func stopLoading() {
        let expectation = loadingStopped
        loadingStopped = nil
        expectation?.fulfill()
    }

    func didReceive(viewModel _: [TransactionHistorySectionModel]) {}

    func set(dragableState _: DraggableState, animated _: Bool) {}

    func set(contentInsets _: UIEdgeInsets, for _: DraggableState) {}

    func canDrag(from _: DraggableState) -> Bool { false }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame _: CGRect) {}
}

final class HistoryInteractorDummy: TransactionHistoryInteractorInputProtocol {
    func setup() {}

    func set(filter _: WalletHistoryFilter) {}

    func retryLocalFilter() {}

    func remakeSubscriptions() {}

    func loadNext() {}
}

final class HistoryWireframeDummy: TransactionHistoryWireframeProtocol {
    func showFilter(
        from _: TransactionHistoryViewProtocol,
        filter _: WalletHistoryFilter,
        delegate _: TransactionHistoryFilterEditingDelegate?
    ) {}

    func showOperationDetails(from _: TransactionHistoryViewProtocol, operation _: TransactionHistoryItem) {}

    func showAssetDetails(from _: TransactionHistoryViewProtocol?, chainAsset _: ChainAsset) {}

    func closeTopModal(from _: TransactionHistoryViewProtocol) {}
}
