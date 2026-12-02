import XCTest
@testable import novawallet
import BigInt
import Cuckoo
import Operation_iOS
import SubstrateSdk

final class PooledBalanceUpdatingServiceTests: XCTestCase {
    private enum Timing {
        // longer than the first backoff step of BaseSyncService (0.3 * e, about 0.8 s) and than the poll
        // period of a predicate expectation
        static let syncTimeout: TimeInterval = 5
    }

    private let accountId = AccountId.random(of: 32)!

    func testRuntimeWithPoolsIsSubscribedWithoutStakingConfig() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain(nativeStakings: nil).nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools])

        // when
        setup.service.setup()

        // then
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(setup.connection.subscribedMethods, [RPCMethod.storageSubscribe])
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
    }

    func testRuntimeWithoutPoolsRequestsNothingAndRemovesKeptStake() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])
            .nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withoutPools])

        // when
        setup.service.setup()

        // then
        wait(for: [expectSynced(setup.service)], timeout: Timing.syncTimeout)

        XCTAssertTrue(setup.repository.models.isEmpty)
        XCTAssertEqual(setup.repository.removedIdentifiers, [setup.keptBalance.identifier])
        XCTAssertTrue(setup.connection.subscribedMethods.isEmpty)
        XCTAssertEqual(setup.service.retryAttempt, 0)
    }

    func testRuntimeWithoutPoolsWritesNothingWhenNoStakeIsKept() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withoutPools], keepsStake: false)

        // when
        setup.service.setup()

        // then
        wait(for: [expectSynced(setup.service)], timeout: Timing.syncTimeout)

        XCTAssertTrue(setup.repository.removedIdentifiers.isEmpty)
        XCTAssertTrue(setup.connection.subscribedMethods.isEmpty)
        XCTAssertEqual(setup.service.retryAttempt, 0)
    }

    func testRuntimeUpgradeRemovingPoolsDropsSubscriptionAndKeptStake() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools, .withoutPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        // when
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))

        // then
        wait(for: [setup.connection.cancelled], timeout: Constants.defaultExpectationDuration)
        wait(for: [expectSynced(setup.service)], timeout: Timing.syncTimeout)

        XCTAssertTrue(setup.repository.models.isEmpty)
        XCTAssertEqual(setup.connection.subscribedMethods.count, 1)
    }

    func testRuntimeUpgradeKeepingPoolsDoesNotResubscribe() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools, .withPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        let resubscribed = setup.connection.expectNoSubscription()

        // when
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))

        // then
        wait(for: [resubscribed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(setup.runtimeStore.runtimeRequests, 2)
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
    }

    // With delegated staking a part of the stake is held on the member's own account and is subscribed
    // separately. A runtime that gets it while the service runs has to be subscribed anew, otherwise that
    // part is counted twice until the app restarts.
    func testRuntimeUpgradeAddingDelegatedStakingResubscribesAndKeepsStake() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools, .withPoolsAndDelegatedStaking])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        // when
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))

        // then
        wait(for: [setup.connection.cancelled], timeout: Constants.defaultExpectationDuration)
        wait(for: [setup.connection.expectSubscriptions(count: 2)], timeout: Timing.syncTimeout)

        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
        XCTAssertTrue(setup.repository.removedIdentifiers.isEmpty)

        // the same runtime once more changes nothing
        let resubscribed = setup.connection.expectNoSubscription()
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))
        wait(for: [resubscribed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(setup.runtimeStore.runtimeRequests, 3)
    }

    // What is subscribed for a member is decided by the same answer of the runtime that decides the
    // restart: the stake held on the member's own account is one more storage key
    func testStakeOnOwnAccountIsSubscribedByRuntimeThatRestartsSubscriptions() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools, .withPoolsAndDelegatedStaking])

        // the keys of both kinds of state can be made with this runtime
        let stateRuntime = try RuntimeCodingServiceStub(
            factory: PoolsRuntimeFixture.withPoolsAndDelegatedStaking.createCodingFactory()
        )

        let member = NominationPools.PoolMember(
            poolId: 1,
            points: 100,
            lastRecordedRewardCounter: 0,
            unbondingEras: []
        )

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        try deliverPoolMember(member, to: setup, runtimeService: stateRuntime)
        wait(for: [setup.connection.expectSubscriptions(count: 2)], timeout: Timing.syncTimeout)

        XCTAssertEqual(setup.connection.subscribedKeyCounts.last, 3)

        // when
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: chainAsset.chain.chainId))
        wait(for: [setup.connection.expectSubscriptions(count: 3)], timeout: Timing.syncTimeout)

        try deliverPoolMember(member, to: setup, runtimeService: stateRuntime)
        wait(for: [setup.connection.expectSubscriptions(count: 4)], timeout: Timing.syncTimeout)

        // then
        XCTAssertEqual(setup.connection.subscribedKeyCounts.last, 4)
    }

    func testOtherChainRuntimeUpgradeIsIgnored() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools, .withoutPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        // when
        setup.service.processRuntimeCoderReady(event: RuntimeCoderCreated(chainId: "other"))

        // then
        XCTAssertEqual(setup.runtimeStore.runtimeRequests, 1)
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
    }

    func testMissingConnectionKeepsStakeAndIsRetriedWithoutUser() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools], failingConnectionRequests: 1)

        // when
        setup.service.setup()

        // then
        XCTAssertEqual(setup.service.retryAttempt, 1)
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])

        wait(for: [setup.connection.subscribed], timeout: Timing.syncTimeout)

        XCTAssertEqual(setup.runtimeStore.connectionRequests, 2)
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
    }

    // throttle() of the base class stops a sync only while it is in progress, the subscription outlives it
    func testStoppedServiceReleasesSubscriptionOfCompletedSync() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        setup.connection.deliverNoValue()
        wait(for: [expectSynced(setup.service)], timeout: Timing.syncTimeout)
        XCTAssertTrue(setup.repository.models.isEmpty)

        // when
        setup.service.throttle()

        // then
        wait(for: [setup.connection.cancelled], timeout: Constants.defaultExpectationDuration)
        XCTAssertFalse(setup.service.getIsActive())
    }

    func testStoppedServiceCreatesNoSubscriptionOnLateRuntimeAnswer() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools], holdsRuntimeAnswer: true)

        setup.service.setup()
        wait(for: [setup.runtimeStore.runtimeAnswerHeld], timeout: Constants.defaultExpectationDuration)

        let subscribed = setup.connection.expectNoSubscription()

        // when
        setup.service.throttle()
        setup.runtimeStore.releaseRuntimeAnswer()

        // then
        wait(for: [subscribed], timeout: Constants.defaultExpectationDuration)

        XCTAssertFalse(setup.service.getIsActive())
        XCTAssertEqual(setup.repository.models, [setup.keptBalance])
    }

    // The runtime of the fixture predates the member type the app decodes, so membership changes are handed
    // to the service the way its pool member subscription does it, under the lock of the service
    func testLeavingPoolReleasesPoolStateSubscription() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        let member = NominationPools.PoolMember(
            poolId: 1,
            points: 100,
            lastRecordedRewardCounter: 0,
            unbondingEras: []
        )

        try deliverPoolMember(member, to: setup)
        wait(for: [setup.connection.expectSubscriptions(count: 2)], timeout: Timing.syncTimeout)

        // when
        try deliverPoolMember(nil, to: setup)

        // then
        wait(for: [setup.connection.cancelled], timeout: Constants.defaultExpectationDuration)
        wait(for: [expectSynced(setup.service)], timeout: Timing.syncTimeout)

        XCTAssertTrue(setup.repository.models.isEmpty)
        XCTAssertEqual(setup.service.retryAttempt, 0)
    }

    // A change of a subscription that was replaced in the meantime belongs to a sync that is over. The race
    // is staged by holding the lock of the service while the change is on its way and the sync restarts.
    func testChangeOfReplacedSubscriptionIsIgnored() throws {
        // given
        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let setup = try makeSetup(for: chainAsset, runtimes: [.withPools])

        setup.service.setup()
        wait(for: [setup.connection.subscribed], timeout: Constants.defaultExpectationDuration)

        // the replaced subscription is kept alive, otherwise its change may be dropped before it is delivered
        let replacedSubscription = try XCTUnwrap(
            Mirror(reflecting: setup.service).children.first { $0.label == "poolMemberSubscription" }?.value
        )

        // when
        setup.service.mutex.lock()
        setup.connection.deliverNoValue()
        setup.service.performSyncUp()
        setup.service.mutex.unlock()

        // then
        wait(for: [setup.connection.expectSubscriptions(count: 2)], timeout: Timing.syncTimeout)
        setup.service.workingQueue.sync {}
        setup.service.operationQueue.waitUntilAllOperationsAreFinished()

        withExtendedLifetime(replacedSubscription) {
            XCTAssertTrue(setup.repository.removedIdentifiers.isEmpty)
            XCTAssertEqual(setup.repository.models, [setup.keptBalance])
        }
    }
}

private extension PooledBalanceUpdatingServiceTests {
    func deliverPoolMember(
        _ member: NominationPools.PoolMember?,
        to setup: Setup,
        runtimeService: RuntimeCodingServiceProtocol? = nil
    ) throws {
        let remoteSource = try PooledBalanceUpdatingService.RemoteSource(
            connection: setup.connection,
            runtimeService: runtimeService ?? RuntimeCodingServiceStub.createWestendService()
        )

        setup.service.mutex.lock()

        defer {
            setup.service.mutex.unlock()
        }

        setup.service.handlePoolMember(result: .success(member), accountId: accountId, remoteSource: remoteSource)
    }

    struct Setup {
        let service: PooledBalanceUpdatingService
        let repository: RemovalRecordingRepository
        let connection: SubscriptionRecordingEngine
        let runtimeStore: RuntimeConnectionStoreStub
        let keptBalance: PooledAssetBalance
    }

    /// `runtimes` are handed out one by one and the last one stays: the next runtime stands for a runtime upgrade
    func makeSetup(
        for chainAsset: ChainAsset,
        runtimes: [PoolsRuntimeFixture],
        failingConnectionRequests: Int = 0,
        keepsStake: Bool = true,
        holdsRuntimeAnswer: Bool = false
    ) throws -> Setup {
        let keptBalance = PooledAssetBalance(
            chainAssetId: chainAsset.chainAssetId,
            accountId: accountId,
            amount: BigUInt(100),
            poolId: 1
        )

        let repository = RemovalRecordingRepository(models: keepsStake ? [keptBalance] : [])
        let connection = SubscriptionRecordingEngine()

        let runtimeStore = try RuntimeConnectionStoreStub(
            connection: connection,
            codingFactories: runtimes.map { try $0.createCodingFactory() },
            failingConnectionRequests: failingConnectionRequests,
            holdsRuntimeAnswer: holdsRuntimeAnswer
        )

        let service = PooledBalanceUpdatingService(
            accountId: accountId,
            chainAsset: chainAsset,
            repository: AnyDataProviderRepository(repository),
            runtimeConnectionStore: runtimeStore,
            eventCenter: MockEventCenterProtocol().applyingDefaultStub(),
            operationQueue: OperationQueue(),
            workingQueue: DispatchQueue(label: "io.novawallet.tests.pooled.balance"),
            logger: Logger.shared
        )

        return Setup(
            service: service,
            repository: repository,
            connection: connection,
            runtimeStore: runtimeStore,
            keptBalance: keptBalance
        )
    }

    func expectSynced(_ service: PooledBalanceUpdatingService) -> XCTestExpectation {
        XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in !service.getIsSyncing() },
            object: nil
        )
    }
}

/// Records which stored items a service asked to remove, on top of the in-memory repository
private final class RemovalRecordingRepository: DataProviderRepositoryProtocol {
    typealias Model = PooledAssetBalance

    private let storage: DataProviderRepositoryStub<PooledAssetBalance>

    @Atomic(defaultValue: []) private(set) var removedIdentifiers: [String]

    var models: [PooledAssetBalance] { storage.models }

    init(models: [PooledAssetBalance]) {
        storage = DataProviderRepositoryStub(models: models)
    }

    func fetchOperation(
        by modelIdClosure: @escaping () throws -> String,
        options: RepositoryFetchOptions
    ) -> BaseOperation<PooledAssetBalance?> {
        storage.fetchOperation(by: modelIdClosure, options: options)
    }

    func fetchAllOperation(with options: RepositoryFetchOptions) -> BaseOperation<[PooledAssetBalance]> {
        storage.fetchAllOperation(with: options)
    }

    func fetchOperation(
        by request: RepositorySliceRequest,
        options: RepositoryFetchOptions
    ) -> BaseOperation<[PooledAssetBalance]> {
        storage.fetchOperation(by: request, options: options)
    }

    func saveOperation(
        _ updateModelsBlock: @escaping () throws -> [PooledAssetBalance],
        _ deleteIdsBlock: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        storage.saveOperation(updateModelsBlock) { [weak self] in
            let identifiers = try deleteIdsBlock()
            self?.removedIdentifiers.append(contentsOf: identifiers)

            return identifiers
        }
    }

    func replaceOperation(_ newModelsBlock: @escaping () throws -> [PooledAssetBalance]) -> BaseOperation<Void> {
        storage.replaceOperation(newModelsBlock)
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        storage.fetchCountOperation()
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        storage.deleteAllOperation()
    }
}

private final class RuntimeConnectionStoreStub: RuntimeConnectionStoring {
    private let mutex = NSLock()
    private let connection: JSONRPCEngine
    private var codingFactories: [RuntimeCoderFactoryProtocol]
    private let failingConnectionRequests: Int
    private let holdsRuntimeAnswer: Bool
    private var heldRuntimeAnswers: [() -> Void] = []

    private(set) var connectionRequests = 0
    private(set) var runtimeRequests = 0

    let runtimeAnswerHeld = XCTestExpectation(description: "Runtime answer is awaited")

    init(
        connection: JSONRPCEngine,
        codingFactories: [RuntimeCoderFactoryProtocol],
        failingConnectionRequests: Int,
        holdsRuntimeAnswer: Bool
    ) {
        self.connection = connection
        self.codingFactories = codingFactories
        self.failingConnectionRequests = failingConnectionRequests
        self.holdsRuntimeAnswer = holdsRuntimeAnswer

        runtimeAnswerHeld.assertForOverFulfill = false
    }

    func releaseRuntimeAnswer() {
        mutex.lock()
        let answers = heldRuntimeAnswers
        heldRuntimeAnswers = []
        mutex.unlock()

        answers.forEach { $0() }
    }

    func getConnection() throws -> JSONRPCEngine {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        connectionRequests += 1

        guard connectionRequests > failingConnectionRequests else {
            throw ChainRegistryError.connectionUnavailable
        }

        return connection
    }

    func getRuntimeProvider() throws -> RuntimeProviderProtocol {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        runtimeRequests += 1

        let codingFactory = codingFactories.count > 1 ? codingFactories.removeFirst() : codingFactories[0]
        let runtimeProvider = MockRuntimeProviderProtocol()

        stub(runtimeProvider) { stub in
            stub.fetchCoderFactoryOperation().then { [weak self] in
                self?.createCoderFactoryOperation(for: codingFactory) ?? .createWithResult(codingFactory)
            }
        }

        return runtimeProvider
    }

    private func createCoderFactoryOperation(
        for codingFactory: RuntimeCoderFactoryProtocol
    ) -> BaseOperation<RuntimeCoderFactoryProtocol> {
        guard holdsRuntimeAnswer else {
            return .createWithResult(codingFactory)
        }

        return AsyncClosureOperation { [weak self] completion in
            self?.mutex.lock()
            self?.heldRuntimeAnswers.append { completion(.success(codingFactory)) }
            self?.mutex.unlock()

            self?.runtimeAnswerHeld.fulfill()
        }
    }
}
