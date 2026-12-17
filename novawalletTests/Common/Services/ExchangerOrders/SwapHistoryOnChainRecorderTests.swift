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

    func testMeasuredFirstSpendSurvivesOrderHandoffWithoutOverwritingOrder() throws {
        let record = try recordMixedSubmissionWithOrder()
        recorder.recordOutcome(.handedOff(record.localId, remainingFromOperation: nil, amountIn: 99), of: record)
        let stored = try XCTUnwrap(fetchRecord(record.localId))

        XCTAssertEqual(stored.amountIn, 99)
        XCTAssertEqual(stored.order?.orderId, record.order?.orderId)
        XCTAssertEqual(stored.status, .pending)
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

    func testMissingInputAndLaterStepDoNotReplaceSpendRepairedAtHandoff() throws {
        let fee = createFee([.assetHubSwap, .crossChain, .exchanger], amount: 100, direction: .buy)
        let record = try recordSubmission(of: fee)
        let attached = try attachOrder(to: record, phase: .handedOff)
        recorder.recordOutcome(.handedOff(record.localId, remainingFromOperation: nil, amountIn: 101), of: record)
        operationQueue.waitUntilAllOperationsAreFinished()

        let first = AssetExchangeExecutionProgress.executed(operationIndex: 0, txHash: "0x01")
        let second = AssetExchangeExecutionProgress.executed(operationIndex: 1, txHash: "0x02", amountIn: 56)
        let progress = recorder.recordProgress(first, of: record, fee: fee)
        _ = recorder.recordProgress(second, of: progress, fee: fee)

        let stored = try XCTUnwrap(fetchRecord(record.localId))
        XCTAssertEqual(stored.amountIn, 101)
        XCTAssertEqual(stored.txHashes, [txHash("0x01"), txHash("0x02")])
        XCTAssertEqual(stored.order, attached.order)
    }

    func testFailureAfterTheOrderIsCreatedLeavesTheRecordStatusToTheOrder() throws {
        let record = try recordMixedSubmissionWithOrder()

        recorder.recordFailure(
            of: record,
            failure: AssetExchangeOperationFailure(wrapping: CommonError.dataCorruption),
            fee: createFee([.hydraSwap, .exchanger]),
            operationIndex: 1
        )

        XCTAssertEqual(try fetchRecord(record.localId)?.status, .pending)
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

    func testFailedStepHashFollowsTheEarlierStepHashes() throws {
        let fee = createFee([.hydraSwap, .crossChain])
        var record = try recordSubmission(of: fee)

        record = try XCTUnwrap(recorder.recordProgress(.executed(operationIndex: 0, txHash: "0x01"), of: record, fee: fee))

        recorder.recordFailure(
            of: record,
            failure: AssetExchangeOperationFailure(stage: .submitted(txHash: "0x02"), error: CommonError.dataCorruption),
            fee: fee,
            operationIndex: 1
        )

        let storedRecord = try fetchRecord(record.localId)

        XCTAssertEqual(storedRecord?.status, .failed)
        XCTAssertEqual(storedRecord?.txHashes, [txHash("0x01"), txHash("0x02", kind: .failed)])
    }

    func testStepHashSavedAfterTheOrderIsAttachedIsKeptWithTheOrder() throws {
        let fee = createFee([.hydraSwap, .exchanger])
        let runRecord = try recordSubmission(of: fee)
        let attachedRecord = try attachOrder(to: runRecord)

        _ = recorder.recordProgress(.executed(operationIndex: 0, txHash: "0x01"), of: runRecord, fee: fee)

        let storedRecord = try fetchRecord(runRecord.localId)

        XCTAssertEqual(storedRecord?.txHashes, [txHash("0x01")])
        XCTAssertEqual(storedRecord?.amountIn, runRecord.amountIn)
        XCTAssertEqual(storedRecord?.order, attachedRecord.order)
        XCTAssertEqual(storedRecord?.analyticsAmountBucket, "10_to_100")
    }

    func testRunAndTrackedWritesLeaveTheDepositPhaseHashAndBucket() throws {
        let record = try recordMixedSubmissionWithOrder()
        let tracked = ExchangerOrderTrackedState(state: .confirming, pollAfterSeconds: 30, nextCheckAt: Date())

        try run(store.createDepositSaveWrapper(for: record.localId, phase: .handedOff, txHash: "0xdeposit"))
        recorder.recordCompletion(of: record, amountIn: nil, amountOut: 1)
        try run(store.createTrackedStateSaveWrapper(for: record.localId, tracked: tracked))

        let storedRecord = try fetchRecord(record.localId)

        XCTAssertEqual(storedRecord?.order?.localPhase, .handedOff)
        XCTAssertEqual(storedRecord?.order?.depositTxHash, "0xdeposit")
        XCTAssertEqual(storedRecord?.order?.state, .confirming)
        XCTAssertEqual(storedRecord?.analyticsAmountBucket, "10_to_100")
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
        AssetExchangeFee(
            route: CommissionTestFixtures.createRoute(edgeTypes, amount: amount, direction: direction),
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 0, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )
    }

    func txHash(_ hash: ExtrinsicHash, kind: SwapHistoryTxHash.Kind? = nil) -> SwapHistoryTxHash {
        SwapHistoryTxHash(chainId: CommissionTestFixtures.chain.chainId, hash: hash, kind: kind)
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
