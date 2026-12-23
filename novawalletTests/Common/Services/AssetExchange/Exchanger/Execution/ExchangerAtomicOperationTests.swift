import XCTest
import Cuckoo
import Foundation_iOS
import Operation_iOS
@testable import novawallet

final class ExchangerAtomicOperationTests: XCTestCase {
    func testOrderIsStoredAndRegisteredBeforeTheDepositHandsOff() throws {
        let setup = try ExchangerOperationTestSetup()

        guard case let .handedOff(recordId) = try setup.execute() else {
            return XCTFail("Expected a hand-off")
        }

        XCTAssertEqual(setup.events, ["create", "save", "register", "deposit", "result", "register"])
        XCTAssertEqual(setup.savedRecords.first?.localId, recordId)
        XCTAssertEqual(setup.registeredRecords.map(\.localId), [recordId, recordId])
        XCTAssertEqual(setup.resultSaveIds, [recordId])
        XCTAssertEqual(setup.depositRequest?.recipient, setup.createdOrder.depositAddress)
        XCTAssertEqual(setup.depositRequest?.amount, 125_000_000_000)
        XCTAssertEqual(setup.depositRequest?.preservesAccount, true)
        XCTAssertEqual(setup.storedPhases.last, .handedOff)
    }

    func testUnconfirmedTokenDepositHandsOffOnceWithItsOriginalHash() throws {
        let setup = try ExchangerOperationTestSetup()
        setup.depositOutcome = .unconfirmed(txHash: "0x12", reason: ExchangerEvmDepositError.unconfirmedTokenDeposit)

        guard case let .handedOff(recordId) = try setup.execute() else {
            return XCTFail("Expected the unresolved deposit to stay with the order tracker")
        }

        XCTAssertEqual(setup.events, ["create", "save", "register", "deposit", "result", "register"])
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .handedOff])
        XCTAssertEqual(setup.storedHashes, [nil, "0x12"])
        XCTAssertEqual(setup.registeredRecords.last?.localId, recordId)
        XCTAssertEqual(setup.registeredRecords.last?.order?.depositTxHash, "0x12")
    }

    func testRevokingTheRegisteredOrderStopsTheDepositBeforeSending() throws {
        let setup = try ExchangerOperationTestSetup()
        setup.revokeBeforeSending = true

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertTrue(failure?.error is TransactionSubmissionGuard.Rejected)
        }
        XCTAssertEqual(setup.events, ["create", "save", "register", "rejected", "result", "register"])
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .depositFailed])
        XCTAssertEqual(setup.storedHashes, [nil, nil])
    }

    func testFailedOutcomeSaveIsRetriedOnce() throws {
        let setup = try ExchangerOperationTestSetup(resultSaveFailures: 2)

        let outcome = try setup.execute()
        let recordId = try XCTUnwrap(setup.savedRecords.first?.localId)

        XCTAssertEqual(outcome, .handedOff(recordId))
        XCTAssertEqual(setup.events, ["create", "save", "register", "deposit", "result", "result", "register"])
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .handedOff, .handedOff])
        XCTAssertEqual(setup.storedHashes, [nil, "0x01", "0x01"])
        XCTAssertEqual(setup.resultSaveIds, [recordId, recordId])
        let recovered = try XCTUnwrap(setup.registeredRecords.last)
        XCTAssertEqual(recovered.localId, recordId)
        XCTAssertEqual(recovered.order?.localPhase, .handedOff)
        XCTAssertEqual(recovered.order?.depositTxHash, "0x01")
    }

    func testFailedFeeEstimateStopsBeforeOrderCreation() throws {
        let setup = try ExchangerOperationTestSetup()
        setup.failFeeEstimate()

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.events, [])
    }

    func testFailedDepositPreservesSubmittedHashAndUnderlyingError() throws {
        let setup = try ExchangerOperationTestSetup()
        setup.depositOutcome = .failed(txHash: "0x12", error: CommonError.dataCorruption)

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .submitted(txHash: "0x12"))
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .depositFailed])
        XCTAssertEqual(setup.storedHashes, [nil, "0x12"])
    }

    func testStoreFailureStopsBeforeTheDeposit() throws {
        let setup = try ExchangerOperationTestSetup(storeFails: true)

        XCTAssertThrowsError(try setup.execute())
        XCTAssertEqual(setup.events, ["create", "save"])
    }

    func testLaterStepOrdersTheGridAmountAndDepositsAllowingDeath() throws {
        let runId = UUID()
        let setup = try ExchangerOperationTestSetup(amountIn: 125_000_000_123, runId: runId)
        let expectedAmount: Balance = 125_000_000_100

        let outcome = try setup.execute()
        let attached = try XCTUnwrap(setup.savedRecords.last)

        XCTAssertEqual(setup.events, ["create", "attach", "register", "deposit", "result", "register"])
        XCTAssertEqual(setup.orderRequest?.payAmount, expectedAmount)
        XCTAssertEqual(attached.order?.payAmount, ExchangerAmount(units: expectedAmount, scale: 10))
        XCTAssertEqual(setup.depositRequest?.amount, expectedAmount)
        XCTAssertEqual(setup.depositRequest?.recipient, setup.createdOrder.depositAddress)
        XCTAssertEqual(setup.depositRequest?.preservesAccount, false)
        XCTAssertEqual(attached.routeKind, .mixed)
        XCTAssertEqual(attached.legs.map(\.label), [.transfer, .exchange])
        XCTAssertEqual(attached.localId, runId)
        XCTAssertEqual(setup.registeredRecords.map(\.localId), [runId, runId])
        XCTAssertEqual(setup.resultSaveIds, [runId])
        XCTAssertEqual(outcome, .handedOff(runId))
    }

    func testFailedOrderAttachmentStopsBeforeTheDeposit() throws {
        let setup = try ExchangerOperationTestSetup(storeFails: true, runId: UUID())

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.events, ["create", "attach"])
        XCTAssertNil(setup.depositRequest)
    }

    func testMismatchedPayoutIsStoredAsFailedAndNeverDeposited() throws {
        let payout = try AccountId(repeating: 4, count: 20).toAddress(using: .ethereum)
        let setup = try ExchangerOperationTestSetup(echoedPayout: payout)

        XCTAssertThrowsError(try setup.execute())
        XCTAssertEqual(setup.events, ["create", "save", "register"])
        XCTAssertEqual(setup.storedPhases.last, .depositFailed)
    }
}

private final class ExchangerOperationTestSetup {
    let createdOrder: ExchangerCreatedOrder
    var depositOutcome: ExchangerDepositOutcome = .sent(txHash: "0x01")
    var revokeBeforeSending = false
    private(set) var orderRequest: ExchangerOrderRequest?
    private(set) var depositRequest: ExchangerDepositRequest?
    private(set) var savedRecords: [SwapHistoryRecord] = []
    private(set) var registeredRecords: [SwapHistoryRecord] = []
    private(set) var resultSaveIds: [UUID] = []
    private(set) var storedPhases: [ExchangerLocalPhase] = []
    private(set) var storedHashes: [String?] = []
    private(set) var events: [String] = []
    private var awaitingRecordId: UUID?
    private let mutex = NSLock()
    private let queue = OperationQueue()
    private let apiClient = MockExchangerApiClientProtocol()
    private let store = MockSwapHistoryStoreProtocol()
    private let tracker = MockExchangerOrderTracking()
    private let host = MockExchangerDepositHosting()
    private let hostFactory = MockExchangerDepositHostFactoryProtocol()
    private let operation: ExchangerAtomicOperation

    init(
        storeFails: Bool = false,
        resultSaveFailures: Int = 0,
        echoedPayout: AccountAddress? = nil,
        amountIn: Balance = 125_000_000_000,
        runId: UUID? = nil
    ) throws {
        let payChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, assetPresicion: 10)
        let receiveChain = ChainModelGenerator.generateChain(
            assets: [ChainModelGenerator.generateAssetWithId(0, assetPresicion: 18, type: .evmNative)],
            addressPrefix: 1,
            hasSubstrateRuntime: false,
            isEthereumBased: true
        )
        let wallet = AccountGenerator.generateMetaAccount()
        let payAsset = try XCTUnwrap(payChain.utilityChainAsset())
        let receiveAsset = try XCTUnwrap(receiveChain.utilityChainAsset())
        let sender = try XCTUnwrap(wallet.fetch(for: payChain.accountRequest()))
        let payout = try XCTUnwrap(wallet.fetch(for: receiveChain.accountRequest())?.toAddress())
        let pair = ExchangerPair(pay: payAsset.chainAssetId, receive: receiveAsset.chainAssetId)
        let fee = AssetExchangeOperationFee(extrinsicFee: ExtrinsicFee.zero(), feeAsset: pair.pay)

        createdOrder = try Self.createOrder(
            payAsset: payAsset,
            amountIn: amountIn,
            payout: echoedPayout ?? payout.uppercased().replacingOccurrences(of: "0X", with: "0x"),
            refund: XCTUnwrap(sender.toAddress())
        )
        operation = ExchangerAtomicOperation(
            payAsset: payAsset,
            receiveAsset: receiveAsset,
            operationArgs: Self.createArgs(pair: pair, fee: fee, amountIn: amountIn, runId: runId),
            context: ExchangerExecutionContext(
                wallet: wallet,
                apiClient: apiClient,
                availability: ExchangerAvailability(
                    client: apiClient,
                    applicationHandler: ApplicationHandler(),
                    operationQueue: queue,
                    timeProvider: { 0 },
                    logger: Logger.shared
                ),
                store: store,
                tracker: tracker,
                depositHostFactory: hostFactory,
                chainRegistry: MockChainRegistryProtocol().applyDefault(for: [payChain, receiveChain]),
                priceStore: AssetExchangePriceStore(assetListObservable: .init(state: .init(value: .init()))),
                operationQueue: queue,
                timeProvider: { Date() },
                logger: Logger.shared
            )
        )

        stubStore(fails: storeFails, existingRunId: storeFails ? nil : runId, resultSaveFailures: resultSaveFailures)
        stubCollaborators(sender: sender, fee: fee)
    }

    func failFeeEstimate() {
        stub(host) { stub in
            when(stub.createFeeWrapper(for: any())).thenReturn(.createWithError(CommonError.dataCorruption))
        }
    }

    func execute() throws -> AssetExchangeStepOutcome {
        let wrapper = operation.executeStepWrapper(for: operation.swapLimit, hasNextOperation: false)
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    private static func createOrder(
        payAsset: ChainAsset,
        amountIn: Balance,
        payout: AccountAddress,
        refund: AccountAddress
    ) throws -> ExchangerCreatedOrder {
        let precision = payAsset.asset.precision
        let payAmount = ExchangerAmount(
            units: ExchangerAmountFormatter.roundedDownToGrid(amountIn, precision: precision),
            scale: Int(precision)
        )
        return ExchangerCreatedOrder(
            orderId: "a1b2c3d4e5f6a7b8",
            orderKey: try XCTUnwrap(ExchangerApiExamples.orderCredential),
            state: .awaitingDeposit,
            pollAfterSeconds: 30,
            depositAddress: try AccountId(repeating: 3, count: 32).toAddress(using: payAsset.chain.chainFormat),
            payAmount: payAmount,
            sentPayAmount: payAmount,
            receiveEstimate: 1,
            payoutAddress: payout,
            refundAddress: refund
        )
    }

    private static func createArgs(
        pair: ExchangerPair,
        fee: AssetExchangeOperationFee,
        amountIn: Balance,
        runId: UUID?
    ) -> AssetExchangeAtomicOperationArgs {
        let edgeTypes: [AssetExchangeEdgeType] = runId == nil ? [.exchanger] : [.crossChain, .exchanger]
        let reviewedQuote = ExchangerQuote(
            pair: pair,
            payAmount: amountIn,
            receiveEstimate: 1,
            limits: ExchangerPayLimits(min: 1, max: nil),
            durationMinutes: nil,
            warning: nil
        )
        let route = AssetExchangeRoute(
            items: CommissionTestFixtures.createPath(edgeTypes).map { edge in
                AssetExchangeRouteItem(
                    edge: edge,
                    amount: 2,
                    quote: 2,
                    details: edge.type == .exchanger ? .exchanger(reviewedQuote) : nil
                )
            },
            amount: 2,
            direction: .sell
        )
        let slippage = BigRational.percent(of: 1)
        let runEstimation = AssetExchangeFee(
            route: route,
            operationFees: edgeTypes.map { _ in fee },
            intermediateFeesInAssetIn: 0,
            slippage: slippage,
            feeAssetId: pair.pay,
            commission: nil
        )
        let limit = AssetExchangeSwapLimit(direction: .sell, amountIn: amountIn, amountOut: 1, slippage: slippage)
        return AssetExchangeAtomicOperationArgs(
            swapLimit: limit,
            feeAsset: pair.pay,
            commission: nil,
            isFirst: edgeTypes.count == 1,
            runEstimation: runEstimation,
            runSwapRecordId: runId
        )
    }

    private func stubStore(fails: Bool, existingRunId: UUID?, resultSaveFailures: Int) {
        stub(store) { stub in
            when(stub.createSaveWrapper(for: any())).then { [unowned self] record in
                savedRecords.append(record)
                let error = fails ? CommonError.dataCorruption : nil
                return log("save", (), phase: record.order?.localPhase, error: error)
            }
            when(stub.createAttachOrderWrapper(for: any())).then { [unowned self] record in
                savedRecords.append(record)
                let error = record.localId != existingRunId ? CommonError.dataCorruption : nil
                return log("attach", (), phase: record.order?.localPhase, error: error)
            }
            when(stub.createDepositSaveWrapper(for: any(), phase: any(), txHash: any()))
                .then { [unowned self] id, phase, txHash in
                    let error = resultSaveIds.count < resultSaveFailures ? CommonError.dataCorruption : nil
                    resultSaveIds.append(id)
                    return log("result", (), phase: phase, txHash: txHash, error: error)
                }
        }
    }

    private func stubCollaborators(sender: ChainAccountResponse, fee: AssetExchangeOperationFee) {
        stub(apiClient) { stub in
            when(stub.createOrderWrapper(for: any(), sendMark: any())).then { [unowned self] request, mark in
                mark.markSent()
                orderRequest = request
                return log("create", createdOrder)
            }
        }

        stub(tracker) { stub in
            when(stub.register(any())).then { [unowned self] record in
                registeredRecords.append(record)
                awaitingRecordId = record.order?.localPhase == .depositSigning ? record.localId : nil
                _ = log("register", ())
            }
            when(stub.isAwaitingDeposit(for: any(), orderId: any())).then { [unowned self] recordId, orderId in
                recordId == awaitingRecordId && orderId == createdOrder.orderId
            }
        }

        stub(host) { stub in
            when(stub.senderAccount.get).thenReturn(sender)
            when(stub.orderApproval.get).thenReturn(nil)
            when(stub.createFeeWrapper(for: any())).thenReturn(.createWithResult(fee))
            when(stub.createDepositWrapper(for: any(), submissionGuard: any()))
                .then { [unowned self] request, submissionGuard in
                    depositRequest = request
                    if revokeBeforeSending {
                        XCTAssertTrue(submissionGuard.isValid())
                        awaitingRecordId = nil
                    }

                    do {
                        try submissionGuard.check()
                        return log("deposit", depositOutcome)
                    } catch {
                        return log("rejected", ExchangerDepositOutcome.failed(txHash: nil, error: error))
                    }
                }
        }

        stub(hostFactory) { stub in
            when(stub.createHost(for: any())).thenReturn(host)
        }
    }

    private func log<T>(
        _ event: String,
        _ result: T,
        phase: ExchangerLocalPhase? = nil,
        txHash: String? = nil,
        error: Error? = nil
    ) -> CompoundOperationWrapper<T> {
        mutex.lock()
        events.append(event)
        storedPhases += phase.map { [$0] } ?? []
        storedHashes += phase.map { _ in [txHash] } ?? []
        mutex.unlock()

        return error.map { .createWithError($0) } ?? .createWithResult(result)
    }
}
