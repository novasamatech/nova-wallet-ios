import XCTest
@testable import novawallet
import Operation_iOS
import BigInt

final class AssetExchangeExecutionManagerTests: XCTestCase {
    func testExecutedStepReadsTheHashOnlyAfterTheAmountIsReady() throws {
        var hash: ExtrinsicHash?
        let source = ClosureOperation<Balance> {
            hash = "0x12"
            return 500
        }
        let wrapper = CompoundOperationWrapper(targetOperation: source).executedStep { hash }
        let completed = expectation(description: "Executed step")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(
            try wrapper.targetOperation.extractNoCancellableResultData(),
            AssetExchangeExecutedStep(amountOut: 500, txHash: "0x12")
        )
    }

    func testCancelledSourceSkipsTheSuccessTransform() {
        let source = ClosureOperation<Balance> { 500 }
        let wrapper = CompoundOperationWrapper(targetOperation: source).mapped { amount in
            XCTFail("Cancelled amount reached the transform")
            return amount
        }
        source.cancel()
        wrapper.targetOperation.start()

        XCTAssertThrowsError(try wrapper.targetOperation.extractNoCancellableResultData()) { error in
            XCTAssertEqual(error as? BaseOperationError, .parentOperationCancelled)
        }
    }

    func testOnChainOperationsCompleteWithLastMeasuredAmount() throws {
        let outcome = try execute(
            first: .init(amountOut: 990_000, txHash: nil),
            last: .init(amountOut: 984_000, txHash: nil)
        )

        XCTAssertEqual(outcome, .completed(amountOut: 984_000))
    }

    func testOnlyFirstSpendAndVerifiedFinalOutputReachCompletion() throws {
        let outcome = try execute(
            first: .init(amountOut: 990_000, txHash: nil, amountIn: 1_001_000, isOutputVerified: false),
            last: .init(amountOut: 984_000, txHash: nil, amountIn: 985_000)
        )

        XCTAssertEqual(outcome, .completed(amountOut: 984_000, amountIn: 1_001_000))
    }

    func testUnverifiedFinalBoundDoesNotBecomeActualOutput() throws {
        let outcome = try execute(
            first: .init(amountOut: 990_000, txHash: nil, amountIn: 999_000),
            last: .init(amountOut: 984_000, txHash: nil, amountIn: 985_000, isOutputVerified: false)
        )

        XCTAssertEqual(outcome, .completed(amountOut: nil, amountIn: 999_000))
    }

    private func execute(
        first: AssetExchangeExecutedStep,
        last: AssetExchangeExecutedStep
    ) throws -> AssetExchangeExecutionOutcome {
        let route = CommissionTestFixtures.createRoute([.assetHubSwap, .assetHubSwap], amount: 1_000_000, direction: .buy)

        let fee = AssetExchangeFee(
            route: route,
            operationFees: [createOperationFee(amount: 0), createOperationFee(amount: 5000)],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 1, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )

        let operations = route.items.enumerated().map { index, item in
            StubAtomicOperation(
                edges: [],
                args: AssetExchangeAtomicOperationArgs(
                    swapLimit: AssetExchangeSwapLimit(
                        direction: route.direction,
                        amountIn: item.amount,
                        amountOut: item.quote,
                        slippage: fee.slippage
                    ),
                    feeAsset: item.edge.origin,
                    commission: nil,
                    isFirst: index == 0
                ),
                result: index == 0 ? first : last
            )
        }

        let manager = AssetExchangeExecutionManager(
            operations: operations,
            fee: fee,
            operationQueue: OperationQueue(),
            progressClosure: { _ in },
            notificationQueue: .global(),
            logger: Logger.shared
        )

        let operation = LongrunOperation(longrun: AnyLongrun(longrun: manager))

        OperationQueue().addOperations([operation], waitUntilFinished: true)

        let outcome = try operation.extractNoCancellableResultData()

        XCTAssertEqual(operations[1].executedLimit?.amountIn, 985_000)
        return outcome
    }

    func testOnlySubmittedXcmTimeoutRevealsDestination() {
        let fee = AssetExchangeFee(
            route: CommissionTestFixtures.createRoute([.hydraSwap, .hydraSwap, .crossChain, .exchanger], amount: 100),
            operationFees: [],
            intermediateFeesInAssetIn: 0,
            slippage: BigRational(numerator: 1, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: nil
        )
        let timeout = AssetExchangeOperationFailure(
            stage: .submitted(txHash: "0x123"),
            error: XcmDepositMonitoringServiceError.timeout
        )
        let unsigned = AssetExchangeOperationFailure(wrapping: XcmDepositMonitoringServiceError.timeout)
        let otherFailure = AssetExchangeOperationFailure(
            stage: .submitted(txHash: "0x123"),
            error: XcmDepositMonitoringServiceError.throttled
        )

        let source = CommissionTestFixtures.asset(2)
        let destination = CommissionTestFixtures.asset(3)
        XCTAssertEqual(fee.assetsToReveal(after: timeout, at: 1), [source, destination])
        XCTAssertEqual(fee.assetsToReveal(after: unsigned, at: 1), [source])
        XCTAssertEqual(fee.assetsToReveal(after: otherFailure, at: 1), [source])
        XCTAssertTrue(fee.assetsToReveal(after: unsigned, at: 0).isEmpty)
        XCTAssertEqual(fee.assetsToReveal(after: timeout, at: 0), [CommissionTestFixtures.asset(0)])
    }

    func testEveryAtomicOperationCarriesTheRunSwapRecordId() throws {
        let route = CommissionTestFixtures.createRoute([.hydraSwap, .crossChain, .exchanger], amount: 1_000_000)
        let runSwapRecordId = UUID()

        let operations = try CommissionTestFixtures.makeFactory().prepareAtomicOperations(
            for: route,
            slippage: BigRational(numerator: 1, denominator: 100),
            feeAssetId: CommissionTestFixtures.asset(0),
            commission: CommissionTestFixtures.createPolicy().resolveCommission(for: route),
            runSwapRecordId: runSwapRecordId
        )

        let recordIds = operations.map { ($0 as? StubAtomicOperation)?.args.runSwapRecordId }

        XCTAssertEqual(recordIds, [runSwapRecordId, runSwapRecordId, runSwapRecordId])
    }
}

private extension AssetExchangeExecutionManagerTests {
    func createOperationFee(amount: Balance) -> AssetExchangeOperationFee {
        AssetExchangeOperationFee(
            submissionFee: .init(
                amountWithAsset: .init(amount: amount, asset: CommissionTestFixtures.asset(0)),
                payer: nil,
                weight: .init(refTime: 0, proofSize: 0)
            ),
            postSubmissionFee: .init(paidByAccount: [], paidFromAmount: [])
        )
    }
}
