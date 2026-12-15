import BigInt
import Cuckoo
import Operation_iOS
import SubstrateSdk
import Web3Core
import XCTest
@testable import novawallet

final class EvmNativeSubscriptionManagerTests: XCTestCase {
    private typealias HeadUpdate = JSONRPCSubscriptionUpdate<EvmSubscriptionMessage.NewHeadsUpdate>
    private typealias BalanceCallback = (Result<String, Error>) -> Void

    private let connection = MockTestJSONRPCEngine()
    private let factory = MockEvmBalanceUpdateServiceFactoryProtocol()
    private let updateHandler = MockEvmBalanceUpdateHandling()
    private let eventCenter = MockEventCenterProtocol().applyingDefaultStub()
    private let queue = DispatchQueue(label: "EvmNativeSubscriptionManagerTests")
    private let operationQueue = OperationQueue()

    private let subscribed = XCTestExpectation(description: "Subscription set up after initial balance")
    private let secondRead = XCTestExpectation(description: "Second head read starts")
    private let thirdRead = XCTestExpectation(description: "Third head read starts")

    private var deliverHead: ((HeadUpdate) -> Void)?
    private var requests: [BalanceCallback?] = []
    private var startedHeads: [BigUInt] = []
    private var completions: [EvmNativeUpdateServiceCompletionClosure] = []

    private enum Failure { case setup, rpc, dropped, persistence }
    private var failure: Failure?

    func testEthereumDrainsNewestHeadOnFailureAndSuccessAndDropsPendingOnStop() throws {
        try checkFailure(.rpc)
    }

    func testEthereumDrainsOnlyAfterSDKDropsUnansweredRead() throws {
        try checkFailure(.dropped)
    }

    func testThrownRequestKeepsTransferBlock() throws {
        try checkFailure(.setup)
    }

    func testFailedSaveKeepsTransferBlock() throws {
        try checkFailure(.persistence)
    }

    func testDroppedCompletionLeavesReusedRequestIdAlone() throws {
        let manager = try startManager(chainId: KnowChainId.ethereum)
        let otherHolder = "0x0000000000000000000000000000000000000002"
        var otherCompletion: BalanceCallback?

        stub(connection) { stub in
            let otherParams = ParameterMatcher<EvmBalanceMessage.Params?> { $0?.holder == otherHolder }
            when(
                stub.callMethod(
                    equal(to: EvmBalanceMessage.method),
                    params: otherParams,
                    options: any(),
                    completion: any()
                )
            ).then { (_, _, _, completion: BalanceCallback?) in
                otherCompletion = completion
                return 2
            }
        }

        let otherRead = expectation(description: "Reused ID still delivers the other holder's balance")
        try queue.sync {
            try sendHeads([1])
            XCTAssertEqual(requests.count, 2)
            dropFirstHeadCallback()
            let identifier = try connection.callMethod(
                EvmBalanceMessage.method,
                params: EvmBalanceMessage.Params(holder: otherHolder, block: .latest),
                options: .init(resendOnReconnect: true)
            ) { (result: Result<String, Error>) in
                XCTAssertEqual(try? result.get(), "0x2")
                otherRead.fulfill()
            }
            XCTAssertEqual(identifier, 2)
            try sendHeads([2])
        }

        wait(for: [secondRead], timeout: 2)
        try queue.sync {
            XCTAssertEqual(startedHeads, [1, 2])
            try manager.stop()
            verify(connection, never()).cancelForIdentifiers(equal(to: [2]))
            try XCTUnwrap(otherCompletion)(.success("0x2"))
        }
        wait(for: [otherRead], timeout: 2)
    }

    func testStopBeforeDroppedCallbackCleanupSkipsReleasedIdAndPendingHead() throws {
        let manager = try startManager(chainId: KnowChainId.ethereum)
        try queue.sync {
            try sendHeads([1, 2])
            dropFirstHeadCallback()
            try manager.stop()
        }

        queue.sync {
            verify(connection, never()).cancelForIdentifiers(equal(to: [2]))
            verify(connection, times(1)).cancelForIdentifiers(equal(to: [100]))
            verify(eventCenter, never()).notify(with: anyBalanceChange())
            XCTAssertEqual(startedHeads, [1])
        }
    }

    func testOtherChainCancelsPreviousReadAndRejectsStaleCompletion() throws {
        let manager = try startManager(chainId: KnowChainId.moonbeam)
        try queue.sync {
            try sendHeads([1, 2])
            XCTAssertEqual(startedHeads, [1, 2])
            verify(connection, times(1)).cancelForIdentifiers(equal(to: [2]))
            try XCTUnwrap(completions.first)(true)
            verify(eventCenter, never()).notify(with: anyBalanceChange())
            try manager.stop()
            verify(connection, times(1)).cancelForIdentifiers(equal(to: [3]))
        }
    }

    func testRetryFindsBalanceChangeInObservedPendingBlocks() throws {
        try checkHistory(observed: [10, 11, 14, 14], firstBalance: "0x1", expected: [10, 11, 14])
    }

    func testNextFetchFindsBalanceChangeAcrossSkippedHeads() throws {
        try checkHistory(observed: [10, 11, 14, 16], firstBalance: "0x0", expected: [11, 14, 16, 20])
    }

    func testLongRetryLimitsHistoryToActiveAndFiveRecentObservedHeads() throws {
        try checkHistory(observed: [1, 2, 4, 6, 8, 10, 12], firstBalance: "0x1", expected: [1, 4, 6, 8, 10, 12])
    }

    func testFailedReadKeepsTransferBlockUntilNextChange() throws {
        try checkHistory(observed: [10, 11], firstBalance: "invalid", next: [11], expected: [10, 11])
    }

    func testFailedHeadExpiresBeforeMoreRecentPendingHeads() throws {
        try checkHistory(observed: [1, 2, 3, 4, 5, 6], firstBalance: "invalid", next: [7], expected: [2, 3, 4, 5, 6, 7])
    }

    func testFailedActiveHeadOverflowsBeforePromotion() throws {
        try checkHistory(observed: Array(10 ... 16), firstBalance: "invalid", next: [16], expected: [11, 12, 13, 14, 15, 16])
    }

    func testPromotedHeadDoesNotDisplacePendingHistoryOrSuppressRefresh() throws {
        try checkHistory(
            observed: [10, 11, 12], firstBalance: "0x0",
            next: [13, 14, 15, 16, 12], expected: [11, 12, 13, 14, 15, 16]
        )
    }

    private func checkHistory(
        observed: [Int], firstBalance: String, next: [Int] = [20], expected: [BigUInt]
    ) throws {
        let historyQueue = OperationQueue()
        historyQueue.isSuspended = true
        defer {
            historyQueue.cancelAllOperations()
            historyQueue.isSuspended = false
        }

        let updater = try historyFactory(historyQueue).createNativeAssetHistoryUpdater(
            for: accountId, chainAssetId: .init(chainId: chain.chainId, assetId: 0)
        )
        let manager = try startManager(chainId: KnowChainId.ethereum, historyUpdater: updater)
        try queue.sync {
            try sendHeads(observed)
            XCTAssertEqual(requests.count, 2)
            XCTAssertEqual(startedHeads, [BigUInt(observed[0])])
            verify(connection, never()).cancelForIdentifiers(any())
            switch failure {
            case .setup: break
            case .dropped: dropFirstHeadCallback()
            case .rpc: try XCTUnwrap(requests.last ?? nil)(.failure(URLError(.timedOut)))
            default: try XCTUnwrap(requests.last ?? nil)(.success(firstBalance))
            }
        }
        wait(for: [secondRead], timeout: 2)

        try queue.sync {
            if failure == .dropped { try XCTUnwrap(completions.first)(true) }
            if failure != nil {
                verify(eventCenter, never()).notify(with: anyBalanceChange())
            }
            try sendHeads(next)
            XCTAssertEqual(requests.count, 3)
            try XCTUnwrap(requests.last ?? nil)(.success("0x1"))
        }
        wait(for: [thirdRead], timeout: 2)

        try queue.sync {
            XCTAssertEqual(startedHeads.map { Int($0) }, [observed.first, observed.last, next.last].compactMap { $0 })
            verify(connection, never()).cancelForIdentifiers(any())
            try sendHeads([30])
            try manager.stop()
            verify(connection, times(1)).cancelForIdentifiers(equal(to: [4]))
            verify(connection, times(1)).cancelForIdentifiers(equal(to: [100]))
            try XCTUnwrap(completions.last)(true)
            try sendHeads([31])
            XCTAssertEqual(startedHeads.count, 3)
            verify(eventCenter, times(1)).notify(with: anyBalanceChange())
            let blocks = historyQueue.operations.compactMap { operation in
                let request = operation as? JSONRPCOperation<SubstrateSdk.JSON, EthereumBlockObject>
                return request?.parameters?.arrayValue?.first?.stringValue
            }
            XCTAssertEqual(blocks.sorted(), expected.map { $0.toHexString() }.sorted())
        }
    }

    private let chain = ChainModelGenerator.generateChain(
        defaultChainId: KnowChainId.ethereum, generatingAssets: 1, addressPrefix: 0, isEthereumBased: true
    )
    private let registry = MockChainRegistryProtocol()
    private let accountId = Data(repeating: 1, count: 20)

    private func historyFactory(_ queue: OperationQueue) -> EvmTransactionHistoryUpdaterFactory {
        stub(registry) { stub in
            when(stub.getChain(for: equal(to: chain.chainId))).thenReturn(chain)
            when(stub.getOneShotConnection(for: any())).thenReturn(connection)
        }
        return EvmTransactionHistoryUpdaterFactory(
            storageFacade: SubstrateStorageTestFacade(), chainRegistry: registry,
            eventCenter: eventCenter, operationQueue: queue, logger: Logger.shared
        )
    }

    func testNativeAttachmentValidatesChainBeforeCacheAndResolvesBalanceConnectionOnlyAtStartup() {
        stubConnection()
        let history = historyFactory(operationQueue)
        stub(registry) { stub in
            when(stub.getConnection(for: any())).thenReturn(MockConnection())
        }
        let balances = EvmBalanceUpdateServiceFactory(
            storageFacade: history.storageFacade, chainRegistry: registry,
            operationQueue: operationQueue, logger: Logger.shared
        )
        let service = WalletRemoteEvmSubscriptionService(
            chainRegistry: registry, balanceUpdateServiceFactory: balances,
            eventCenter: eventCenter, logger: Logger.shared
        )
        func attach() -> UUID? {
            service.attachNativeBalance(
                for: .init(accountId: accountId, chain: chain, assetId: 0),
                transactionHistoryUpdaterFactory: history, queue: nil, closure: nil
            )
        }

        XCTAssertNotNil(attach())
        XCTAssertNotNil(attach())
        stub(registry) { when($0.getChain(for: any())).thenReturn(nil) }
        XCTAssertNil(attach())
        verify(registry, times(1)).getConnection(for: any())
        verify(registry, times(1)).getOneShotConnection(for: any())
        XCTAssertEqual(requests.count, 1)
    }

    private func stubConnection() {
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
                subscribed.fulfill()
                return 100
            }

            when(
                stub.callMethod(
                    equal(to: EvmBalanceMessage.method),
                    params: any(EvmBalanceMessage.Params.self),
                    options: any(),
                    completion: any()
                )
            ).then { [unowned self] (_, params, _, completion: BalanceCallback?) in
                guard case .latest? = params?.block, let completion else {
                    XCTFail("Expected a latest balance read with a completion")
                    return 0
                }

                if failure == .setup, requests.count == 1 {
                    requests.append(nil)
                    throw URLError(.cannotConnectToHost)
                }
                requests.append(completion)
                switch requests.count {
                case 3: secondRead.fulfill()
                case 4: thirdRead.fulfill()
                default: break
                }
                return UInt16(requests.count)
            }

            when(stub.cancelForIdentifiers(any())).thenDoNothing()
        }
    }

    private func stubServices() {
        var storedBalance = BigUInt.zero
        stub(updateHandler) { stub in
            when(stub.onBalanceUpdateWrapper(balances: any(), holder: any(), block: any()))
                .then { [unowned self] balances, _, block in
                    if failure == .persistence, case .exact(1)? = block {
                        return .createWithError(CocoaError(.fileWriteUnknown))
                    }
                    guard let balance = balances.values.first else {
                        XCTFail("Missing native balance")
                        return .createWithResult(false)
                    }
                    defer { storedBalance = balance }
                    return .createWithResult(balance != storedBalance)
                }
        }

        stub(factory) { stub in
            when(
                stub.createNativeBalanceUpdateService(
                    for: any(), chainAssetId: any(), block: any(), completionClosure: any()
                )
            ).then { [unowned self] holder, chainAssetId, block, completion in
                if case let .exact(number)? = block.updateDetectedAt {
                    startedHeads.append(number)
                    if let completion {
                        completions.append(completion)
                    }
                }

                return EvmNativeBalanceUpdateService(
                    holder: holder, chainAssetId: chainAssetId, connection: connection,
                    updateHandler: updateHandler, operationQueue: operationQueue, workQueue: queue,
                    block: block, logger: Logger.shared, completion: completion
                )
            }
        }
    }

    private func startManager(
        chainId: ChainModel.Id,
        historyUpdater: EvmNativeTransactionHistoryUpdaterProtocol? = nil
    ) throws -> EvmNativeSubscriptionManager {
        stubConnection()
        stubServices()

        let manager = EvmNativeSubscriptionManager(
            chainId: chainId,
            params: .init(
                holder: "0x0000000000000000000000000000000000000001",
                assetId: 0,
                transactionHistoryUpdater: historyUpdater
            ),
            serviceFactory: factory, connection: connection, eventCenter: eventCenter, logger: nil
        )

        try queue.sync {
            try manager.start()
            try XCTUnwrap(requests.first ?? nil)(.success("0x0"))
        }

        wait(for: [subscribed], timeout: 2)
        return manager
    }

    private func checkFailure(_ failure: Failure) throws {
        self.failure = failure
        try checkHistory(observed: [1, 2, 3], firstBalance: "0x1", next: [4, 5], expected: [1, 2, 3, 4, 5])
    }

    private func dropFirstHeadCallback() {
        clearInvocations(connection)
        requests[1] = nil
    }

    private func sendHeads(_ blocks: [Int]) throws {
        let send = try XCTUnwrap(deliverHead)
        for block in blocks {
            try send(makeHead(block))
        }
    }

    private func makeHead(_ block: Int) throws -> HeadUpdate {
        let number = String(block, radix: 16)
        let json = """
        {"jsonrpc":"2.0","method":"eth_subscription","params":{"subscription":"test","result":{"number":"0x\(number)"}}}
        """
        return try JSONDecoder().decode(HeadUpdate.self, from: Data(json.utf8))
    }

    private func anyBalanceChange() -> ParameterMatcher<EventProtocol> {
        ParameterMatcher { $0 is AssetBalanceChanged }
    }
}
