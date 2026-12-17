import XCTest
import Operation_iOS
@testable import novawallet

final class SwapHistoryOnChainRecorderTests: XCTestCase {
    private let operationQueue = OperationQueue()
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

        let wallet = try saveWallet()
        let record = try XCTUnwrap(recorder.recordSubmission(of: fee, networkFee: nil, metaId: wallet.info.metaId))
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

    func testFailureAfterTheOrderIsCreatedLeavesTheRecordStatusToTheOrder() throws {
        let record = try recordMixedSubmissionWithOrder()

        recorder.recordFailure(
            of: record,
            failure: AssetExchangeOperationFailure(wrapping: CommonError.dataCorruption),
            afterSubmittedSteps: true
        )

        XCTAssertEqual(try fetchRecord(record.localId)?.status, .pending)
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
    func saveWallet() throws -> ManagedMetaAccountModel {
        let wallet = ManagedMetaAccountModel(info: AccountGenerator.generateMetaAccount())
        let walletSave = AccountRepositoryFactory(storageFacade: storageFacade)
            .createManagedMetaAccountRepository(for: nil, sortDescriptors: [])
            .saveOperation({ [wallet] }, { [] })
        operationQueue.addOperations([walletSave], waitUntilFinished: true)
        _ = try walletSave.extractNoCancellableResultData()
        return wallet
    }

    func recordMixedSubmissionWithOrder() throws -> SwapHistoryRecord {
        let fee = AssetExchangeFee(
            route: CommissionTestFixtures.createRoute([.hydraSwap, .exchanger], amount: 1),
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 0, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )

        let wallet = try saveWallet()

        var record = try XCTUnwrap(recorder.recordSubmission(of: fee, networkFee: nil, metaId: wallet.info.metaId))

        record.analyticsAmountBucket = "10_to_100"
        record.order = ExchangerOrderRecord(
            orderId: "order0000000001",
            payAsset: record.legs[0].assetOut,
            receiveAsset: record.receiveChainAssetId,
            payAmount: ExchangerAmount(units: 1, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: .depositSigning,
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
