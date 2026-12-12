import XCTest
@testable import novawallet
import Operation_iOS
import BigInt

final class AssetExchangeExecutionManagerTests: XCTestCase {
    func testOnChainOperationsCompleteWithLastMeasuredAmount() throws {
        let route = CommissionTestFixtures.createRoute([.hydraSwap, .crossChain], amount: 1_000_000)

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
                        direction: .sell,
                        amountIn: item.amount,
                        amountOut: item.quote,
                        slippage: fee.slippage
                    ),
                    feeAsset: item.edge.origin,
                    commission: nil,
                    isFirst: index == 0
                ),
                amountOut: index == 0 ? 990_000 : 984_000
            )
        }

        let manager = AssetExchangeExecutionManager(
            operations: operations,
            fee: fee,
            operationQueue: OperationQueue(),
            operationStartClosure: { _ in },
            notificationQueue: .global(),
            logger: Logger.shared
        )

        let operation = LongrunOperation(longrun: AnyLongrun(longrun: manager))

        OperationQueue().addOperations([operation], waitUntilFinished: true)

        XCTAssertEqual(try operation.extractNoCancellableResultData(), .completed(amountOut: 984_000))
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
