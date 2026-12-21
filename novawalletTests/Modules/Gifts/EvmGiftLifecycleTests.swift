import XCTest
import Cuckoo
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmNativeBalanceUpdateServiceTests: XCTestCase {
    private let repository = AnyDataProviderRepository(InMemoryDataProviderRepository<AssetBalance>())
    private let queue = OperationQueue()
    private let serial = DispatchQueue(label: "test.gift.balance")

    private var chainId: ChainModel.Id = "chain"

    func testTeardownCancelsOneRequestPerHolderAndIgnoresLateCallbacksAfterRestart() throws {
        try checkTeardown()
    }

    func testEthereumTeardownIgnoresLateCallbacksAfterRestart() throws {
        chainId = KnowChainId.ethereum
        try checkTeardown()
    }

    private func checkTeardown() throws {
        let engine = HeldBalanceEngine()
        let holders: [UInt8] = [1, 2]
        let services = holders.map { holder in
            makeService(holder: holder, engine: engine) { _ in XCTFail("Cancelled update for holder \(holder)") }
        }
        services.forEach {
            $0.setup()
            $0.setup()
        }
        XCTAssertEqual(engine.responses.count, 2)
        services.forEach { $0.throttle() }
        XCTAssertEqual(engine.cancelled, [1, 2])

        let updated = expectation(description: "Both replacements stored their balances")
        updated.expectedFulfillmentCount = holders.count
        let replacements = holders.map { holder in
            makeService(holder: holder, engine: engine) { _ in updated.fulfill() }
        }
        replacements.forEach { $0.setup() }
        XCTAssertEqual(engine.responses.count, 4)

        engine.responses.prefix(2).forEach { $0("0xff") }
        serial.sync {}
        services.forEach { $0.performSyncUp() }
        XCTAssertTrue(try storedBalances().isEmpty)
        XCTAssertEqual(engine.responses.count, 4)

        for (callback, balance) in zip(engine.responses.suffix(2), ["0x11", "0x22"]) {
            callback(balance)
        }
        wait(for: [updated], timeout: Constants.defaultExpectationDuration)
        let balances = try storedBalances()
        XCTAssertEqual(balances.count, 2)
        XCTAssertEqual(balances.first { $0.accountId == Data(repeating: 1, count: 20) }?.totalInPlank, 0x11)
        XCTAssertEqual(balances.first { $0.accountId == Data(repeating: 2, count: 20) }?.totalInPlank, 0x22)
        replacements.forEach { $0.throttle() }
        XCTAssertTrue((services + replacements).allSatisfy { !$0.getIsActive() })
        XCTAssertEqual(engine.cancelled, [1, 2])
    }

    func testInitialBalanceErrorAndMalformedResponseRecoverWithoutReopening() throws {
        try checkInitialRecovery()
    }

    func testEthereumInitialBalanceErrorAndMalformedResponseRecoverWithoutReopening() throws {
        chainId = KnowChainId.ethereum
        try checkInitialRecovery()
    }

    private func checkInitialRecovery() throws {
        let engine = BalanceEngine()
        let updated = expectation(description: "Subscription recovered")
        let service = makeService(holder: 1, engine: engine) { _ in updated.fulfill() }

        service.setup()
        wait(for: [updated], timeout: 10)
        service.throttle()
        XCTAssertEqual(engine.requests, 3)
        XCTAssertEqual(try storedBalances().map(\.totalInPlank), [0x42])
    }
}

private extension EvmNativeBalanceUpdateServiceTests {
    func storedBalances() throws -> [AssetBalance] {
        let done = expectation(description: "Read balances after queued writes")
        let fetch = repository.fetchAllOperation(with: .init())
        fetch.completionBlock = { done.fulfill() }
        queue.addBarrierBlock { fetch.start() }
        wait(for: [done], timeout: Constants.defaultExpectationDuration)
        return try fetch.extractNoCancellableResultData()
    }

    func makeService(
        holder: UInt8,
        engine: TestJSONRPCEngine,
        completion: @escaping EvmNativeUpdateServiceCompletionClosure
    ) -> EvmNativeBalanceUpdateService {
        let registry = MockChainRegistryProtocol()
        stub(registry) { stub in
            when(stub.getOneShotConnection(for: any())).thenReturn(engine)
            when(stub.chainsSubscribe(any(), runningInQueue: any(), filterStrategy: any(), updateClosure: any()))
                .thenDoNothing()
            when(stub.chainsUnsubscribe(any())).thenDoNothing()
        }
        return EvmNativeBalanceUpdateService(
            holder: Data(repeating: holder, count: 20).toHex(includePrefix: true),
            chainAssetId: ChainAssetId(chainId: chainId, assetId: 0),
            read: EvmBalanceRead(connection: engine, chainId: chainId, registry: registry),
            updateHandler: EvmBalanceUpdatePersistentHandler(repository: repository, operationQueue: queue),
            operationQueue: queue,
            workQueue: serial,
            block: .init(updateDetectedAt: nil, fetchRequestedAt: .latest),
            logger: Logger.shared,
            completion: completion
        )
    }
}

class HeldBalanceEngine: TestJSONRPCEngine {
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

final class HeldBalanceSocket: HeldBalanceEngine, ChainConnection {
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

private final class BalanceEngine: TestJSONRPCEngine {
    var requests = 0

    override func callMethod<P: Encodable, T: Decodable>(
        _: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        requests += 1
        let value = requests == 2 ? "not-a-balance" : "0x42"

        if requests == 1 {
            completion?(.failure(JSONRPCOperationError.timeout))
        } else if let result = value as? T {
            completion?(.success(result))
        }

        return UInt16(requests)
    }
}
