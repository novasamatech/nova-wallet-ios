import Foundation
import Operation_iOS

struct AssetExchangeExecutedStep: Equatable {
    let amountOut: Balance
    let txHash: ExtrinsicHash?
    let amountIn: Balance?
    let isOutputVerified: Bool

    init(amountOut: Balance, txHash: ExtrinsicHash?, amountIn: Balance? = nil, isOutputVerified: Bool = true) {
        self.amountOut = amountOut
        self.txHash = txHash
        self.amountIn = amountIn
        self.isOutputVerified = isOutputVerified
    }
}

enum AssetExchangeStepOutcome: Equatable {
    case executed(AssetExchangeExecutedStep)
    case handedOff(UUID)
}

enum AssetExchangeExecutionProgress: Equatable {
    case started(operationIndex: Int)
    case executed(operationIndex: Int, txHash: ExtrinsicHash, amountIn: Balance? = nil)
}

enum AssetExchangeExecutionOutcome: Equatable {
    case completed(amountOut: Balance?, amountIn: Balance? = nil)
    case handedOff(UUID, remainingFromOperation: Int?, amountIn: Balance? = nil)
}

extension CompoundOperationWrapper where ResultType == Balance {
    func executedStep(
        submittedTxHash: @escaping () -> ExtrinsicHash?
    ) -> CompoundOperationWrapper<AssetExchangeExecutedStep> {
        let amountOutOperation = targetOperation

        let stepOperation = ClosureOperation<AssetExchangeExecutedStep> {
            AssetExchangeExecutedStep(
                amountOut: try amountOutOperation.extractNoCancellableResultData(),
                txHash: submittedTxHash()
            )
        }

        stepOperation.addDependency(amountOutOperation)

        return insertingTail(operation: stepOperation).failingWithSubmissionStage(submittedTxHash)
    }
}
