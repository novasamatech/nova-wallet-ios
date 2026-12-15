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
