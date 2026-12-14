import Foundation
import Operation_iOS

struct AssetExchangeExecutedStep: Equatable {
    let amountOut: Balance
    let txHash: ExtrinsicHash?
}

enum AssetExchangeStepOutcome: Equatable {
    case executed(AssetExchangeExecutedStep)
    case handedOff(UUID)
}

enum AssetExchangeExecutionProgress: Equatable {
    case started(operationIndex: Int)
    case executed(operationIndex: Int, txHash: ExtrinsicHash)
}

enum AssetExchangeExecutionOutcome: Equatable {
    case completed(amountOut: Balance)
    case handedOff(UUID, remainingFromOperation: Int?)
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
