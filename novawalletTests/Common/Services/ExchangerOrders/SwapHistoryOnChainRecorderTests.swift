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

    func testRunAndTrackedWritesLeaveTheDepositPhaseHashAndBucket() throws {
        let record = try recordMixedSubmissionWithOrder()
        let tracked = ExchangerOrderTrackedState(state: .confirming, pollAfterSeconds: 30, nextCheckAt: Date())

        try run(store.createDepositSaveWrapper(for: record.localId, phase: .handedOff, txHash: "0xdeposit"))
        recorder.recordCompletion(of: record, amountOut: 1)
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
    func createFee(_ edgeTypes: [AssetExchangeEdgeType]) -> AssetExchangeFee {
        AssetExchangeFee(
            route: CommissionTestFixtures.createRoute(edgeTypes, amount: 1),
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 0, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )
    }

    func recordMixedSubmissionWithOrder() throws -> SwapHistoryRecord {
        let fee = createFee([.hydraSwap, .exchanger])

        let wallet = ManagedMetaAccountModel(info: AccountGenerator.generateMetaAccount())
        let walletSave = AccountRepositoryFactory(storageFacade: storageFacade)
            .createManagedMetaAccountRepository(for: nil, sortDescriptors: [])
            .saveOperation({ [wallet] }, { [] })
        operationQueue.addOperations([walletSave], waitUntilFinished: true)

        var record = try XCTUnwrap(
            recorder.recordSubmission(
                of: fee,
                networkFee: nil,
                priceStore: AssetExchangePriceStore(assetListObservable: .init(state: .init(value: .init()))),
                metaId: wallet.info.metaId
            )
        )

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
