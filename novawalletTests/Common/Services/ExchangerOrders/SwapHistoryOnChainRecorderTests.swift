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

        record = try XCTUnwrap(recorder.recordProgress(.executed(operationIndex: 0, txHash: "0x01"), of: record, fee: fee))
        record = try XCTUnwrap(recorder.recordProgress(.executed(operationIndex: 1, txHash: "0x02"), of: record, fee: fee))
        recorder.recordCompletion(of: record, amountOut: 1)

        let storedRecord = try fetchRecord(record.localId)

        XCTAssertEqual(storedRecord?.status, .completed)
        XCTAssertEqual(storedRecord?.txHashes, [txHash("0x01"), txHash("0x02")])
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
        XCTAssertEqual(storedRecord?.order, attachedRecord.order)
        XCTAssertEqual(storedRecord?.analyticsAmountBucket, "10_to_100")
    }

    func testSubmissionKeepsPricesOfTheRouteAssetsOnly() throws {
        let prices = [0, 2, 5].reduce(into: [ChainAssetId: PriceData]()) {
            $0[CommissionTestFixtures.asset($1)] = PriceData(
                identifier: "\($1)",
                price: "\($1).5",
                dayChange: nil,
                currencyId: 1
            )
        }

        let record = try recordSubmission(of: createFee([.hydraSwap, .crossChain]), prices: prices)

        XCTAssertEqual(
            try fetchRecord(record.localId)?.fiatPrices,
            SwapHistoryFiatPrices(
                currencyId: 1,
                prices: [CommissionTestFixtures.asset(0): "0.5", CommissionTestFixtures.asset(2): "2.5"]
            )
        )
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

    func txHash(_ hash: ExtrinsicHash, kind: SwapHistoryTxHash.Kind? = nil) -> SwapHistoryTxHash {
        SwapHistoryTxHash(chainId: CommissionTestFixtures.chain.chainId, hash: hash, kind: kind)
    }

    func recordSubmission(
        of fee: AssetExchangeFee,
        prices: [ChainAssetId: PriceData] = [:]
    ) throws -> SwapHistoryRecord {
        let wallet = ManagedMetaAccountModel(info: AccountGenerator.generateMetaAccount())
        let walletSave = AccountRepositoryFactory(storageFacade: storageFacade)
            .createManagedMetaAccountRepository(for: nil, sortDescriptors: [])
            .saveOperation({ [wallet] }, { [] })
        operationQueue.addOperations([walletSave], waitUntilFinished: true)

        let priceStore = AssetExchangePriceStore(
            assetListObservable: .init(state: .init(value: AssetListModel(priceResult: .success(prices))))
        )

        return try XCTUnwrap(
            recorder.recordSubmission(of: fee, networkFee: nil, priceStore: priceStore, metaId: wallet.info.metaId)
        )
    }

    func recordMixedSubmissionWithOrder() throws -> SwapHistoryRecord {
        try attachOrder(to: recordSubmission(of: createFee([.hydraSwap, .exchanger])))
    }

    func attachOrder(to record: SwapHistoryRecord) throws -> SwapHistoryRecord {
        var record = record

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
