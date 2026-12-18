import BigInt
import Cuckoo
import Operation_iOS
import SubstrateSdk
import Web3Core
import XCTest
@testable import novawallet

final class EvmNativeSubscriptionManagerTests: XCTestCase {
    private typealias HeadUpdate = JSONRPCSubscriptionUpdate<EvmSubscriptionMessage.NewHeadsUpdate>

    private final class PendingRead: BaseSyncService {
        var complete: EvmNativeUpdateServiceCompletionClosure?
        private(set) var stopped = false

        override func performSyncUp() {}

        override func stopSyncUp() {
            stopped = true
        }
    }

    private let connection = MockTestJSONRPCEngine()
    private let factory = MockEvmBalanceUpdateServiceFactoryProtocol()
    private let eventCenter = MockEventCenterProtocol().applyingDefaultStub()
    private let historyQueue = OperationQueue()
    private var deliverHead: ((HeadUpdate) -> Void)?
    private var currentRead: PendingRead?
    private var startedHeads: [BigUInt] = []

    private let chain = ChainModelGenerator.generateChain(
        defaultChainId: KnowChainId.ethereum, generatingAssets: 1, addressPrefix: 0, isEthereumBased: true
    )
    private let holder = "0x0000000000000000000000000000000000000001"
    private let http = HeldBalanceEngine()
    private let socket = HeldBalanceSocket()
    private lazy var current: JSONRPCEngine = http
    private let registry = MockChainRegistryProtocol()
    private let repository = AnyDataProviderRepository(InMemoryDataProviderRepository<AssetBalance>())
    private let queue = OperationQueue()
    private let serial = DispatchQueue(label: "test.balance.recovery")
    private var updateChain: (([DataProviderChange<ChainModel>]) -> Void)?
    private var now = ContinuousClock.Instant.now
    private var onCompletion: (() -> Void)?

    private var serviceFactory: WalletSubscriptionEvmBalanceServiceFactory {
        WalletSubscriptionEvmBalanceServiceFactory(
            updateHandler: EvmBalanceUpdatePersistentHandler(repository: repository, operationQueue: queue),
            chainRegistry: registry, operationQueue: queue, logger: Logger.shared
        )
    }

    override func setUp() {
        super.setUp()
        stub(registry) { stub in
            when(stub.getConnection(for: any())).thenReturn(socket)
            when(stub.getOneShotConnection(for: any())).then { [unowned self] _ in current }
            when(stub.chainsUnsubscribe(any())).thenDoNothing()
            when(stub.chainsSubscribe(any(), runningInQueue: any(), filterStrategy: any(), updateClosure: any()))
                .then { [unowned self] (_, _, _, update: @escaping ([DataProviderChange<ChainModel>]) -> Void) in
                    updateChain = update
                }
        }
    }

    private func switchEngine(to engine: JSONRPCEngine) throws {
        current = engine
        try XCTUnwrap(updateChain)([.update(newItem: chain)])
    }

    private func storedBalance() throws -> BigUInt? {
        let done = expectation(description: "Read after queued balance writes")
        let fetch = repository.fetchAllOperation(with: .init())
        fetch.completionBlock = { done.fulfill() }
        queue.addBarrierBlock { fetch.start() }
        wait(for: [done], timeout: Constants.defaultExpectationDuration)
        return try fetch.extractNoCancellableResultData().first?.totalInPlank
    }

    private func startHeadUpdates() throws -> EvmNativeSubscriptionManager {
        let manager = try startManager()
        stub(factory) { stub in
            when(
                stub.createNativeBalanceUpdateService(
                    for: any(), chainAssetId: any(), block: any(), completionClosure: any()
                )
            ).then { [unowned self] holder, assetId, block, completion in
                if case let .exact(number)? = block.updateDetectedAt {
                    startedHeads.append(number)
                }
                let read = EvmBalanceRead(
                    connection: current, chainId: assetId.chainId, registry: registry, now: { [unowned self] in now }
                )
                return EvmNativeBalanceUpdateService(
                    holder: holder, chainAssetId: assetId, read: read,
                    updateHandler: EvmBalanceUpdatePersistentHandler(repository: repository, operationQueue: queue),
                    operationQueue: queue, workQueue: serial, block: block, logger: Logger.shared
                ) { [weak self] changes in
                    completion?(changes)
                    if changes != nil {
                        self?.onCompletion?()
                    }
                }
            }
        }
        return manager
    }

    override func tearDown() {
        historyQueue.cancelAllOperations()
        historyQueue.isSuspended = false
        super.tearDown()
    }

    func testSlowReadKeepsOnlyNewestPendingReadAndFiveRecentHistoryBlocks() throws {
        let manager = try startManager()
        try sendHeads([1, 2, 4, 6, 8, 10, 12])
        XCTAssertEqual(startedHeads, [1])
        let active = try XCTUnwrap(currentRead)
        XCTAssertFalse(active.stopped)

        try XCTUnwrap(active.complete)(true)
        XCTAssertEqual(startedHeads, [1, 12])
        assertHistory([1, 4, 6, 8, 10, 12])

        let promoted = try XCTUnwrap(currentRead)
        try sendHeads([13, 14])
        try manager.stop()
        XCTAssertTrue(promoted.stopped)
        try XCTUnwrap(promoted.complete)(true)
        XCTAssertEqual(startedHeads, [1, 12])
        assertHistory([1, 4, 6, 8, 10, 12])
        verify(connection, times(1)).cancelForIdentifiers(equal(to: [100]))
    }

    func testFailedReadRetainsTransferBlockAndIgnoresLateSuccess() throws {
        let manager = try startManager()
        try sendHeads([10, 11, 14])
        let complete = try XCTUnwrap(currentRead?.complete)
        complete(nil)
        XCTAssertEqual(startedHeads, [10, 14])

        complete(true)
        assertHistory([])
        try XCTUnwrap(currentRead?.complete)(true)
        assertHistory([10, 11, 14])
        try manager.stop()
    }

    func testRetryAfterConnectionSwitchStartsOnNewEngine() throws {
        let service = try serviceFactory.createNativeBalanceUpdateService(
            for: holder,
            chainAssetId: .init(chainId: chain.chainId, assetId: 0),
            block: .init(updateDetectedAt: nil, fetchRequestedAt: .latest),
            completionClosure: nil
        )
        service.setup()
        service.throttle()
        current = socket
        service.setup()
        XCTAssertEqual(http.responses.count, 1)
        XCTAssertEqual(socket.responses.count, 1)
        service.throttle()
    }

    func testSharedInitialReadMovesToNewEngineWithoutDuplicatingOwners() throws {
        let subscribed = expectation(description: "Native subscription after replacement")
        socket.didSubscribe = { subscribed.fulfill() }
        let service = EvmRemoteSubscriptionService(
            chainRegistry: registry,
            balanceUpdateServiceFactory: serviceFactory,
            eventCenter: MockEventCenterProtocol().applyingDefaultStub(),
            logger: Logger.shared
        )
        let ids = try (0 ..< 2).map { _ in
            try service.attachToSubscription(
                on: chain.chainId,
                request: .native(.init(holder: holder, assetId: 0, transactionHistoryUpdater: nil)),
                cacheKey: holder,
                queue: nil,
                closure: nil
            )
        }

        try switchEngine(to: http)
        XCTAssertEqual(http.responses.count, 1)
        try switchEngine(to: socket)
        XCTAssertTrue(http.cancelled.isEmpty)
        service.detachFromSubscription(holder, subscriptionId: ids[0], queue: nil, closure: nil)
        XCTAssertTrue(socket.cancelled.isEmpty)

        try XCTUnwrap(socket.responses.first)("0x42")
        wait(for: [subscribed], timeout: Constants.defaultExpectationDuration)
        try XCTUnwrap(http.responses.first)("0xff")
        XCTAssertEqual(try storedBalance(), 0x42)
        let detached = expectation(description: "Last owner detached")
        socket.didCancel = { detached.fulfill() }
        service.detachFromSubscription(holder, subscriptionId: ids[1], queue: nil, closure: nil)
        wait(for: [detached], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(socket.cancelled, [101])
    }

    func testStandaloneInitialTokenBatchMovesToNewEngineAndSubscribesOnce() throws {
        let subscribed = expectation(description: "Both log filters after replacement")
        subscribed.expectedFulfillmentCount = 2
        socket.didSubscribe = { subscribed.fulfill() }
        let contract = EvmAssetContractId(
            chainAssetId: .init(chainId: chain.chainId, assetId: 1),
            contract: Data(repeating: 2, count: 20).toHex(includePrefix: true)
        )
        let manager = ERC20SubscriptionManager(
            chainId: chain.chainId,
            params: .init(holder: holder, contracts: [contract], transactionHistoryUpdater: nil),
            serviceFactory: serviceFactory, connection: socket, eventCenter: nil, logger: nil
        )
        try manager.start()
        try switchEngine(to: socket)
        XCTAssertTrue(http.cancelled.isEmpty)
        try XCTUnwrap(socket.responses.first)("0x42")
        wait(for: [subscribed], timeout: Constants.defaultExpectationDuration)
        try XCTUnwrap(http.responses.first)("0xff")
        XCTAssertEqual(try storedBalance(), 0x42)
        try manager.stop()
        XCTAssertEqual(socket.cancelled, [101, 102])
    }

    func testHeadSwitchRejectsLateReplyAndPreservesPendingHead() throws {
        let manager = try startHeadUpdates()
        try sendHeads([10])
        now = now.advanced(by: .seconds(90))
        try sendHeads([11])
        XCTAssertEqual(http.responses.count, 1)
        XCTAssertTrue(http.cancelled.isEmpty)

        try switchEngine(to: socket)
        XCTAssertTrue(http.cancelled.isEmpty)
        XCTAssertEqual(socket.responses.count, 1)
        try XCTUnwrap(http.responses.first)("0xfe")
        serial.sync {}
        XCTAssertNil(try storedBalance())

        let persisted = expectation(description: "Replacement persisted")
        onCompletion = { persisted.fulfill() }
        try XCTUnwrap(socket.responses.first)("0x42")
        wait(for: [persisted], timeout: Constants.defaultExpectationDuration)
        try XCTUnwrap(http.responses.first)("0xff")
        serial.sync {}
        XCTAssertEqual(try storedBalance(), 0x42)
        XCTAssertEqual(startedHeads, [10, 11])
        XCTAssertEqual(socket.responses.count, 2)
        try manager.stop()
        XCTAssertEqual(socket.cancelled, [2])
    }

    func testFirstHeadAtSocketDeadlineReplacesOnlyTheUnansweredRead() throws {
        current = socket
        let manager = try startHeadUpdates()
        try sendHeads([10])
        now = now.advanced(by: .seconds(JSONRPCTimeout.singleNode - 1))
        try sendHeads([11])
        serial.sync {}
        XCTAssertEqual(startedHeads, [10])
        XCTAssertTrue(socket.cancelled.isEmpty)

        now = now.advanced(by: .seconds(1))
        try sendHeads([12])
        serial.sync {}
        XCTAssertEqual(startedHeads, [10, 12])
        XCTAssertTrue(socket.cancelled.isEmpty)

        let persisted = expectation(description: "Newest balance stored")
        onCompletion = { persisted.fulfill() }
        try XCTUnwrap(socket.responses.last)("0x42")
        wait(for: [persisted], timeout: Constants.defaultExpectationDuration)
        try XCTUnwrap(socket.responses.first)("0xff")
        serial.sync {}
        XCTAssertEqual(try storedBalance(), 0x42)
        try manager.stop()
        XCTAssertTrue(socket.cancelled.isEmpty)
    }

    func testDeadlineDoesNotCancelPersistenceOrReleasedIdentifiers() throws {
        current = socket
        let manager = try startHeadUpdates()
        try sendHeads([10])
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        try XCTUnwrap(socket.responses.first)("0x42")
        serial.sync {}
        now = now.advanced(by: .seconds(90))
        try sendHeads([11])
        XCTAssertTrue(socket.cancelled.isEmpty)
        XCTAssertEqual(startedHeads, [10])

        let persisted = expectation(description: "Original write completed")
        onCompletion = { persisted.fulfill() }
        queue.isSuspended = false
        wait(for: [persisted], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(try storedBalance(), 0x42)
        XCTAssertEqual(startedHeads, [10, 11])

        socket.responses.removeAll()
        serial.sync {}
        try manager.stop()
        XCTAssertTrue(socket.cancelled.isEmpty)
    }

    private func assertHistory(_ expected: [BigUInt], line: UInt = #line) {
        let blocks = historyQueue.operations.compactMap { operation in
            let request = operation as? JSONRPCOperation<SubstrateSdk.JSON, EthereumBlockObject>
            return request?.parameters?.arrayValue?.first?.stringValue
        }
        XCTAssertEqual(blocks.sorted(), expected.map { $0.toHexString() }.sorted(), line: line)
    }

    private func startManager() throws -> EvmNativeSubscriptionManager {
        historyQueue.isSuspended = true
        stubServices()
        let chain = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.ethereum, generatingAssets: 1, addressPrefix: 0, isEthereumBased: true
        )
        let registry = MockChainRegistryProtocol()
        stub(registry) { stub in
            when(stub.getChain(for: equal(to: chain.chainId))).thenReturn(chain)
            when(stub.getOneShotConnection(for: any())).thenReturn(connection)
        }
        let updater = try EvmTransactionHistoryUpdaterFactory(
            storageFacade: SubstrateStorageTestFacade(), chainRegistry: registry,
            eventCenter: eventCenter, operationQueue: historyQueue, logger: Logger.shared
        ).createNativeAssetHistoryUpdater(
            for: Data(repeating: 1, count: 20), chainAssetId: .init(chainId: chain.chainId, assetId: 0)
        )
        let manager = EvmNativeSubscriptionManager(
            chainId: chain.chainId,
            params: .init(
                holder: "0x0000000000000000000000000000000000000001",
                assetId: 0,
                transactionHistoryUpdater: updater
            ),
            serviceFactory: factory, connection: connection, eventCenter: eventCenter, logger: nil
        )
        try manager.start()
        try XCTUnwrap(currentRead?.complete)(false)
        return manager
    }

    private func stubServices() {
        stub(connection) { stub in
            when(
                stub.subscribe(
                    equal(to: EvmSubscriptionMessage.subscribeMethod),
                    params: any(EvmSubscriptionMessage.NewHeadsParams.self),
                    unsubscribeMethod: any(),
                    updateClosure: any(),
                    failureClosure: any()
                )
            ).then { [unowned self] (_, _, _, update: @escaping (HeadUpdate) -> Void, _) in
                deliverHead = update
                return 100
            }
            when(stub.cancelForIdentifiers(any())).thenDoNothing()
        }

        stub(factory) { stub in
            when(
                stub.createNativeBalanceUpdateService(
                    for: any(), chainAssetId: any(), block: any(), completionClosure: any()
                )
            ).then { [unowned self] _, _, block, completion in
                if case let .exact(number)? = block.updateDetectedAt {
                    startedHeads.append(number)
                }
                let read = PendingRead()
                read.complete = completion
                currentRead = read
                return read
            }
        }
    }

    private func sendHeads(_ blocks: [Int]) throws {
        let send = try XCTUnwrap(deliverHead)
        for block in blocks {
            let number = String(block, radix: 16)
            let json = """
            {"jsonrpc":"2.0","method":"eth_subscription","params":{"subscription":"test","result":{"number":"0x\(number)"}}}
            """
            try send(JSONDecoder().decode(HeadUpdate.self, from: Data(json.utf8)))
        }
    }
}

private class HeldBalanceEngine: TestJSONRPCEngine {
    var responses: [(String) -> Void] = []
    var cancelled: [UInt16] = []
    var didCancel: (() -> Void)?

    override func callMethod<P: Encodable, T: Decodable>(
        _: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        responses.append { value in
            guard let balance = value as? T else { return XCTFail("Expected native balance") }
            completion?(.success(balance))
        }
        return UInt16(responses.count)
    }

    override func submitBatch(
        for _: JSONRPCBatchId,
        options _: JSONRPCOptions,
        completion: (([Result<SubstrateSdk.JSON, Error>]) -> Void)?
    ) throws -> [UInt16] {
        responses.append { value in completion?([.success(.stringValue(value))]) }
        return [UInt16(responses.count)]
    }

    override func cancelForIdentifiers(_ identifiers: [UInt16]) {
        cancelled += identifiers
        didCancel?()
    }
}

private final class HeldBalanceSocket: HeldBalanceEngine, ChainConnection {
    let urls: [URL] = []
    var state: WebSocketEngine.State { .notConnected(url: nil) }
    var didSubscribe: (() -> Void)?
    private var subscription: UInt16 = 100

    func changeUrls(_: [URL]) {}
    func connect() {}
    func disconnect(_: Bool) {}

    override func subscribe<P: Encodable, T: Decodable>(
        _: String, params _: P?,
        unsubscribeMethod _: String,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        subscription += 1
        didSubscribe?()
        return subscription
    }
}
