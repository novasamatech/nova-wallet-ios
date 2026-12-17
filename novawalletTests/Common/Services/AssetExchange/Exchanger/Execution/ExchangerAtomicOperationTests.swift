import XCTest
import Cuckoo
import Foundation_iOS
import Operation_iOS
@testable import novawallet

final class ExchangerAtomicOperationTests: XCTestCase {
    func testOrderIsStoredAndRegisteredBeforeTheDepositHandsOff() throws {
        let setup = ExchangerOperationTestSetup()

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

    func testRevokingTheRegisteredOrderStopsTheDepositBeforeSending() {
        let setup = ExchangerOperationTestSetup()
        setup.revokeBeforeSending = true

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertTrue(failure?.error is TransactionSubmissionGuard.Rejected)
        }
        XCTAssertEqual(setup.events, ["create", "save", "register", "result", "register"])
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .depositFailed])
        XCTAssertEqual(setup.storedHashes, [nil, nil])
    }

    func testFailedOutcomeSaveIsRetriedOnce() throws {
        let setup = ExchangerOperationTestSetup(resultSaveFailures: 2)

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

    func testFailedFeeEstimateStopsBeforeOrderCreation() {
        let setup = ExchangerOperationTestSetup()
        setup.failFeeEstimate()

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.events, [])
    }

    func testFailedDepositPreservesSubmittedHashAndUnderlyingError() {
        let setup = ExchangerOperationTestSetup()
        setup.depositOutcome = .failed(txHash: "0x12", error: CommonError.dataCorruption)

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .submitted(txHash: "0x12"))
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.storedPhases, [.depositSigning, .depositFailed])
        XCTAssertEqual(setup.storedHashes, [nil, "0x12"])
    }

    func testStoreFailureStopsBeforeTheDeposit() {
        let setup = ExchangerOperationTestSetup(storeFails: true)

        XCTAssertThrowsError(try setup.execute())
        XCTAssertEqual(setup.events, ["create", "save"])
    }

    func testLaterStepOrdersTheGridAmountAndDepositsAllowingDeath() throws {
        let runId = UUID()
        let setup = ExchangerOperationTestSetup(amountIn: 125_000_000_123, runId: runId)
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

    func testFailedOrderAttachmentStopsBeforeTheDeposit() {
        let setup = ExchangerOperationTestSetup(storeFails: true, runId: UUID())

        XCTAssertThrowsError(try setup.execute()) { error in
            let failure = error as? AssetExchangeOperationFailure
            XCTAssertEqual(failure?.stage, .notSubmitted)
            XCTAssertEqual(failure?.error as? CommonError, .dataCorruption)
        }
        XCTAssertEqual(setup.events, ["create", "attach"])
        XCTAssertNil(setup.depositRequest)
    }

    func testMismatchedPayoutIsStoredAsFailedAndNeverDeposited() {
        let setup = ExchangerOperationTestSetup(echoedPayout: try? Data.random(of: 20)!.toAddress(using: .ethereum))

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
    ) {
        let edgeTypes: [AssetExchangeEdgeType] = runId == nil ? [.exchanger] : [.crossChain, .exchanger]
        let payChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, assetPresicion: 10)
        let payAsset = payChain.utilityChainAsset()!
        let receiveChain = ChainModelGenerator.generateChain(
            assets: [ChainModelGenerator.generateAssetWithId(0, assetPresicion: 18, type: .evmNative)],
            addressPrefix: 1,
            hasSubstrateRuntime: false,
            isEthereumBased: true
        )
        let wallet = AccountGenerator.generateMetaAccount()
        let sender = wallet.fetch(for: payChain.accountRequest())!
        let payout = wallet.fetch(for: receiveChain.accountRequest())!.toAddress()!

        let precision = payAsset.asset.precision
        let payAmount = ExchangerAmount(
            units: ExchangerAmountFormatter.roundedDownToGrid(amountIn, precision: precision),
            scale: Int(precision)
        )
        createdOrder = ExchangerCreatedOrder(
            orderId: "a1b2c3d4e5f6a7b8",
            state: .awaitingDeposit,
            pollAfterSeconds: 30,
            depositAddress: try! Data.random(of: 32)!.toAddress(using: payChain.chainFormat),
            payAmount: payAmount,
            sentPayAmount: payAmount,
            receiveEstimate: 1,
            payoutAddress: echoedPayout ?? payout.uppercased().replacingOccurrences(of: "0X", with: "0x"),
            refundAddress: sender.toAddress()!
        )

        let feeAsset = payChain.utilityChainAssetId()!
        let swapLimit = AssetExchangeSwapLimit(direction: .sell, amountIn: amountIn, amountOut: 1, slippage: .percent(of: 1))
        let fee = AssetExchangeOperationFee(extrinsicFee: ExtrinsicFee.zero(), feeAsset: feeAsset)
        let reviewedQuote = ExchangerQuote(
            pair: ExchangerPair(pay: payAsset.chainAssetId, receive: receiveChain.utilityChainAssetId()!),
            payAmount: amountIn,
            receiveEstimate: 1,
            limits: ExchangerPayLimits(min: 1, max: nil),
            durationMinutes: nil,
            warning: nil
        )
        let route = AssetExchangeRoute(
            items: CommissionTestFixtures.createPath(edgeTypes).map { edge in
                AssetExchangeRouteItem(edge: edge, amount: 2, quote: 2, details: edge.type == .exchanger ? .exchanger(reviewedQuote) : nil)
            },
            amount: 2,
            direction: .sell
        )
        let runEstimation = AssetExchangeFee(route: route, operationFees: edgeTypes.map { _ in fee }, intermediateFeesInAssetIn: 0, slippage: .percent(of: 1), feeAssetId: feeAsset, commission: nil)

        operation = ExchangerAtomicOperation(
            payAsset: payAsset,
            receiveAsset: receiveChain.utilityChainAsset()!,
            operationArgs: AssetExchangeAtomicOperationArgs(
                swapLimit: swapLimit,
                feeAsset: feeAsset,
                commission: nil,
                isFirst: edgeTypes.count == 1,
                runEstimation: runEstimation,
                runSwapRecordId: runId
            ),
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

        stubCollaborators(
            sender: sender,
            fee: fee,
            storeFails: storeFails,
            existingRunId: storeFails ? nil : runId,
            resultSaveFailures: resultSaveFailures
        )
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

    private func stubCollaborators(
        sender: ChainAccountResponse,
        fee: AssetExchangeOperationFee,
        storeFails: Bool,
        existingRunId: UUID?,
        resultSaveFailures: Int
    ) {
        stub(apiClient) { stub in
            when(stub.createOrderWrapper(for: any(), sendMark: any())).then { [unowned self] request, mark in
                mark.markSent()
                orderRequest = request
                return log("create", createdOrder)
            }
        }

        stub(store) { stub in
            when(stub.createSaveWrapper(for: any())).then { [unowned self] record in
                savedRecords.append(record)
                return log("save", (), phase: record.order?.localPhase, error: storeFails ? CommonError.dataCorruption : nil)
            }
            when(stub.createAttachOrderWrapper(for: any())).then { [unowned self] record in
                savedRecords.append(record)
                let missing = record.localId != existingRunId
                return log("attach", (), phase: record.order?.localPhase, error: missing ? CommonError.dataCorruption : nil)
            }
            when(stub.createDepositSaveWrapper(for: any(), phase: any(), txHash: any())).then { [unowned self] id, phase, txHash in
                let fails = resultSaveIds.count < resultSaveFailures
                resultSaveIds.append(id)
                return log("result", (), phase: phase, txHash: txHash, error: fails ? CommonError.dataCorruption : nil)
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
            when(stub.createFeeWrapper(for: any())).thenReturn(.createWithResult(fee))
            when(stub.createDepositWrapper(for: any(), submissionGuard: any())).then { [unowned self] request, submissionGuard in
                depositRequest = request
                if revokeBeforeSending {
                    XCTAssertTrue(submissionGuard.isValid())
                    awaitingRecordId = nil
                }

                do {
                    try submissionGuard.check()
                    return log("deposit", depositOutcome)
                } catch {
                    return .createWithResult(.failed(txHash: nil, error: error))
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
