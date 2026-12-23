import XCTest
import Operation_iOS
@testable import novawallet

final class SwapHistoryOnChainRecorderTests: XCTestCase {
    private let operationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let storageFacade = UserDataStorageTestFacade()
    private lazy var store = SwapHistoryStore(storageFacade: storageFacade)
    private lazy var recorder = SwapHistoryOnChainRecorder(
        store: store,
        operationQueue: operationQueue,
        logger: Logger.shared
    )

    func testCompletionUsesMeasuredSpendAndNeverReportsTheBoundAsReceived() throws {
        let fee = AssetExchangeFee(
            route: CommissionTestFixtures.createRoute([.assetHubSwap], amount: 100, direction: .buy),
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 1, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: CommissionTestFixtures.makeCommission(amount: 2)
        )

        let record = try recordSubmission(of: fee)
        operationQueue.waitUntilAllOperationsAreFinished()

        recorder.recordOutcome(.completed(amountOut: nil, amountIn: 101), of: record)
        let stored = try XCTUnwrap(fetchRecord(record.localId))

        XCTAssertEqual(stored.status, .completed)
        XCTAssertEqual(stored.amountIn, 101)
        XCTAssertEqual(stored.amountOutEstimate, 98)
        XCTAssertNil(stored.amountOutActual)
        XCTAssertNil(stored.receivedAmount(precision: 12))
    }

    func testFailedMixedSwapKeepsFirstSpendBeforeAndAfterOrderAttachment() throws {
        for amountIn: Balance in [99, 101] {
            try checkMixedSwap(amountIn: amountIn, attachFirst: false, handedOff: false)
            try checkMixedSwap(amountIn: amountIn, attachFirst: true, handedOff: false)
        }
    }

    func testSuccessfulMixedSwapKeepsFirstSpendBeforeAndAfterOrderAttachment() throws {
        try checkMixedSwap(amountIn: 99, attachFirst: false, handedOff: true)
        try checkMixedSwap(amountIn: 101, attachFirst: true, handedOff: true)
    }

    func testHandoffRepairsFirstSpendBeforeLateProgressAndKeepsTheOrderPending() throws {
        let fee = createFee([.assetHubSwap, .crossChain, .exchanger], amount: 100, direction: .buy)

        for amountIn: Balance in [99, 101] {
            let record = try recordSubmission(of: fee)
            let attached = try attachOrder(to: record, phase: .handedOff)
            recorder.recordOutcome(
                .handedOff(record.localId, remainingFromOperation: nil, amountIn: amountIn),
                of: record
            )

            let handedOff = try XCTUnwrap(fetchRecord(record.localId))
            XCTAssertEqual(handedOff.amountIn, amountIn)
            XCTAssertEqual(handedOff.order, attached.order)
            XCTAssertEqual(handedOff.status, .pending)

            let first = AssetExchangeExecutionProgress.executed(operationIndex: 0, txHash: "0x01")
            let second = AssetExchangeExecutionProgress.executed(operationIndex: 1, txHash: "0x02", amountIn: 56)
            let progress = recorder.recordProgress(first, of: record, fee: fee)
            _ = recorder.recordProgress(second, of: progress, fee: fee)

            let stored = try XCTUnwrap(fetchRecord(record.localId))
            XCTAssertEqual(stored.amountIn, amountIn)
            XCTAssertEqual(stored.txHashes, [txHash("0x01"), txHash("0x02")])
            XCTAssertEqual(stored.order, attached.order)
            XCTAssertEqual(stored.status, .pending)
        }
    }

    func testFailureAfterTheOrderIsCreatedLeavesTheRecordStatusToTheOrder() throws {
        let record = try recordMixedSubmissionWithOrder()

        recorder.recordFailure(
            of: record,
            failure: AssetExchangeOperationFailure(wrapping: CommonError.dataCorruption),
            fee: createFee([.hydraSwap, .exchanger]),
            operationIndex: 1
        )

        let stored = try XCTUnwrap(fetchRecord(record.localId))
        XCTAssertEqual(stored.status, .pending)
        XCTAssertEqual(stored.order, record.order)
        XCTAssertEqual(stored.displayStatus(at: Date()), .pending)
    }

    func testExecutedStepHashesStayAfterCompletion() throws {
        let fee = createFee([.hydraSwap, .crossChain])
        var record = try recordSubmission(of: fee)

        let first = AssetExchangeExecutionProgress.executed(operationIndex: 0, txHash: "0x01", amountIn: 99)
        let second = AssetExchangeExecutionProgress.executed(operationIndex: 1, txHash: "0x02", amountIn: 56)
        record = try XCTUnwrap(recorder.recordProgress(first, of: record, fee: fee))
        record = try XCTUnwrap(recorder.recordProgress(second, of: record, fee: fee))
        XCTAssertEqual(record.amountIn, 99)
        recorder.recordOutcome(.completed(amountOut: 97, amountIn: 99), of: record)

        let storedRecord = try fetchRecord(record.localId)

        XCTAssertEqual(storedRecord?.status, .completed)
        XCTAssertEqual(storedRecord?.amountIn, 99)
        XCTAssertEqual(storedRecord?.amountOutActual, 97)
        XCTAssertEqual(storedRecord?.txHashes, [txHash("0x01"), txHash("0x02")])
    }

    func testLateProgressPreservesSettledAmountsAndAddsTheHash() throws {
        let fee = createFee([.assetHubSwap])
        let record = try recordSubmission(of: fee)
        recorder.recordOutcome(.completed(amountOut: 97, amountIn: 101), of: record)
        operationQueue.waitUntilAllOperationsAreFinished()

        _ = recorder.recordProgress(.executed(operationIndex: 0, txHash: "0x01"), of: record, fee: fee)
        let stored = try XCTUnwrap(fetchRecord(record.localId))

        XCTAssertEqual(stored.amountIn, 101)
        XCTAssertEqual(stored.amountOutActual, 97)
        XCTAssertEqual(stored.txHashes, [txHash("0x01")])
    }

    func testFailedStepHashFollowsTheEarlierStepHashOnItsOwnChain() throws {
        let destination = ChainModelGenerator.generateChain(generatingAssets: 2, addressPrefix: 0)
        let received = ChainAssetId(chainId: destination.chainId, assetId: 1)
        let transfer = StubAssetExchangeEdge(
            origin: CommissionTestFixtures.asset(0),
            destination: received,
            type: .crossChain,
            chain: CommissionTestFixtures.chain
        )
        let swap = StubAssetExchangeEdge(
            origin: received,
            destination: ChainAssetId(chainId: destination.chainId, assetId: 0),
            type: .assetHubSwap,
            chain: destination
        )
        let items = [transfer, swap].map { AssetExchangeRouteItem(edge: AnyAssetExchangeEdge($0), amount: 1, quote: 1) }
        let fee = createFee(for: AssetExchangeRoute(items: items, amount: 1, direction: .sell))
        var record = try recordSubmission(of: fee)

        record = try XCTUnwrap(recorder.recordProgress(.executed(operationIndex: 0, txHash: "0x01"), of: record, fee: fee))

        recorder.recordFailure(
            of: record,
            failure: AssetExchangeOperationFailure(stage: .submitted(txHash: "0x02"), error: CommonError.dataCorruption),
            fee: fee,
            operationIndex: 1
        )

        let storedRecord = try fetchRecord(record.localId)
        let failed = SwapHistoryTxHash(chainId: destination.chainId, hash: "0x02", kind: .failed)

        XCTAssertEqual(storedRecord?.status, .failed)
        XCTAssertEqual(storedRecord?.txHashes, [txHash("0x01"), failed])
    }

    func testLateProgressPreservesTheAttachedOrderThroughDepositAndPolling() throws {
        let fee = createFee([.hydraSwap, .crossChain, .exchanger])
        let record = try recordSubmission(of: fee)
        let attached = try attachOrder(to: record)
        let first = AssetExchangeExecutionProgress.executed(operationIndex: 0, txHash: "0x01")
        let progress = recorder.recordProgress(first, of: record, fee: fee)

        let signing = try XCTUnwrap(fetchRecord(record.localId))
        XCTAssertEqual(signing.txHashes, [txHash("0x01")])
        XCTAssertEqual(signing.amountIn, record.amountIn)
        XCTAssertEqual(signing.order, attached.order)
        XCTAssertEqual(signing.analyticsAmountBucket, "10_to_100")

        try run(store.createDepositSaveWrapper(for: record.localId, phase: .handedOff, txHash: "0xdeposit"))
        let second = AssetExchangeExecutionProgress.executed(operationIndex: 1, txHash: "0x02", amountIn: 56)
        _ = recorder.recordProgress(second, of: progress, fee: fee)
        let tracked = ExchangerOrderTrackedState(state: .confirming, pollAfterSeconds: 30, nextCheckAt: Date())
        try run(store.createTrackedStateSaveWrapper(for: record.localId, tracked: tracked))

        let stored = try XCTUnwrap(fetchRecord(record.localId))
        XCTAssertEqual(stored.txHashes, [txHash("0x01"), txHash("0x02")])
        XCTAssertEqual(stored.amountIn, record.amountIn)
        XCTAssertEqual(stored.status, .pending)
        XCTAssertEqual(stored.order?.orderId, attached.order?.orderId)
        XCTAssertEqual(stored.order?.localPhase, .handedOff)
        XCTAssertEqual(stored.order?.depositTxHash, "0xdeposit")
        XCTAssertEqual(stored.order?.state, .confirming)
        XCTAssertEqual(stored.analyticsAmountBucket, "10_to_100")
    }

    func testAttachingAnOrderToAMissingRecordFailsWithoutInsertingIt() throws {
        let record = try recordMixedSubmissionWithOrder()
        try run(store.createRecordDeleteWrapper(for: record.localId))

        XCTAssertThrowsError(try run(store.createAttachOrderWrapper(for: record)))
        XCTAssertNil(try fetchRecord(record.localId))
    }

    func testFinalHandledWriteSucceedsOnlyOncePerRecord() throws {
        let record = try recordMixedSubmissionWithOrder()

        XCTAssertTrue(try run(store.createFinalHandledSaveWrapper(for: record.localId, at: Date())))
        XCTAssertFalse(try run(store.createFinalHandledSaveWrapper(for: record.localId, at: Date())))
    }
}

private extension SwapHistoryOnChainRecorderTests {
    func checkMixedSwap(amountIn: Balance, attachFirst: Bool, handedOff: Bool) throws {
        let fee = createFee([.assetHubSwap, .exchanger], amount: 100, direction: .buy)
        let record = try recordSubmission(of: fee)
        let phase: ExchangerLocalPhase = handedOff ? .handedOff : .depositFailed
        let first = AssetExchangeExecutionProgress.executed(operationIndex: 0, txHash: "0x01", amountIn: amountIn)

        let progress: SwapHistoryRecord?
        var expected: SwapHistoryRecord
        if attachFirst {
            expected = try attachOrder(to: record, phase: phase)
            progress = recorder.recordProgress(first, of: record, fee: fee)
        } else {
            progress = recorder.recordProgress(first, of: record, fee: fee)
            expected = try attachOrder(to: record, phase: phase)
        }

        expected.amountIn = amountIn
        expected.txHashes = [txHash("0x01")]
        XCTAssertEqual(try fetchRecord(record.localId), expected)

        if handedOff {
            recorder.recordOutcome(
                .handedOff(record.localId, remainingFromOperation: nil, amountIn: amountIn),
                of: progress
            )
        } else {
            recorder.recordFailure(
                of: progress,
                failure: AssetExchangeOperationFailure(wrapping: CommonError.dataCorruption),
                fee: fee,
                operationIndex: 1
            )
        }

        let stored = try XCTUnwrap(fetchRecord(record.localId))
        XCTAssertEqual(stored, expected)
        XCTAssertEqual(stored.displayStatus(at: Date()), handedOff ? .pending : .failed)
    }

    func createFee(
        _ edgeTypes: [AssetExchangeEdgeType],
        amount: Balance = 1,
        direction: AssetConversion.Direction = .sell
    ) -> AssetExchangeFee {
        createFee(for: CommissionTestFixtures.createRoute(edgeTypes, amount: amount, direction: direction))
    }

    func createFee(for route: AssetExchangeRoute) -> AssetExchangeFee {
        AssetExchangeFee(
            route: route,
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 0, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )
    }

    func txHash(_ hash: ExtrinsicHash) -> SwapHistoryTxHash {
        SwapHistoryTxHash(chainId: CommissionTestFixtures.chain.chainId, hash: hash)
    }

    func recordSubmission(of fee: AssetExchangeFee) throws -> SwapHistoryRecord {
        let wallet = ManagedMetaAccountModel(info: AccountGenerator.generateMetaAccount())
        let walletSave = AccountRepositoryFactory(storageFacade: storageFacade)
            .createManagedMetaAccountRepository(for: nil, sortDescriptors: [])
            .saveOperation({ [wallet] }, { [] })
        operationQueue.addOperations([walletSave], waitUntilFinished: true)
        _ = try walletSave.extractNoCancellableResultData()

        return try XCTUnwrap(
            recorder.recordSubmission(of: fee, networkFee: nil, metaId: wallet.info.metaId)
        )
    }

    func recordMixedSubmissionWithOrder() throws -> SwapHistoryRecord {
        try attachOrder(to: recordSubmission(of: createFee([.hydraSwap, .exchanger])))
    }

    func attachOrder(
        to record: SwapHistoryRecord,
        phase: ExchangerLocalPhase = .depositSigning
    ) throws -> SwapHistoryRecord {
        var record = record
        let payAsset = try XCTUnwrap(record.legs.dropLast().last?.assetOut)

        record.amountOutEstimate = 87
        record.analyticsAmountBucket = "10_to_100"
        record.order = ExchangerOrderRecord(
            orderId: "order0000000001",
            orderKey: ExchangerApiExamples.orderCredential,
            payAsset: payAsset,
            receiveAsset: record.receiveChainAssetId,
            payAmount: ExchangerAmount(units: 1, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: phase,
            depositTxHash: phase == .handedOff ? "0xdeposit" : nil,
            tracked: ExchangerOrderTrackedState(state: .awaitingDeposit, pollAfterSeconds: 30, nextCheckAt: Date())
        )

        operationQueue.waitUntilAllOperationsAreFinished()
        try run(store.createAttachOrderWrapper(for: record))

        return record
    }

    @discardableResult
    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        operationQueue.waitUntilAllOperationsAreFinished()
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func fetchRecord(_ localId: UUID) throws -> SwapHistoryRecord? {
        operationQueue.waitUntilAllOperationsAreFinished()

        let wrapper = store.createRecordWrapper(for: localId)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
