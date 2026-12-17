import Foundation
import Operation_iOS

protocol AssetExchangeAtomicOperationProtocol {
    var swapLimit: AssetExchangeSwapLimit { get }

    func executeWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation: Bool
    ) -> CompoundOperationWrapper<AssetExchangeExecutedStep>

    func executeStepWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation: Bool
    ) -> CompoundOperationWrapper<AssetExchangeStepOutcome>

    func submitWrapper(
        for swapLimit: AssetExchangeSwapLimit
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel>

    func estimateFee() -> CompoundOperationWrapper<AssetExchangeOperationFee>

    func requiredAmountToGetAmountOut(
        _ amountOutClosure: @escaping () throws -> Balance
    ) -> CompoundOperationWrapper<Balance>
}

extension AssetExchangeAtomicOperationProtocol {
    func executeStepWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation: Bool
    ) -> CompoundOperationWrapper<AssetExchangeStepOutcome> {
        let stepWrapper = executeWrapper(for: swapLimit, hasNextOperation: hasNextOperation)

        let mappingOperation = ClosureOperation<AssetExchangeStepOutcome> {
            .executed(try stepWrapper.targetOperation.extractNoCancellableResultData())
        }

        mappingOperation.addDependency(stepWrapper.targetOperation)

        return stepWrapper.insertingTail(operation: mappingOperation)
    }
}
