import Foundation
import Operation_iOS

protocol AssetExchangeAtomicOperationProtocol {
    var swapLimit: AssetExchangeSwapLimit { get }

    func executeWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation: Bool
    ) -> CompoundOperationWrapper<Balance>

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
        let amountOutWrapper = executeWrapper(for: swapLimit, hasNextOperation: hasNextOperation)

        let mappingOperation = ClosureOperation<AssetExchangeStepOutcome> {
            .amountOut(try amountOutWrapper.targetOperation.extractNoCancellableResultData())
        }

        mappingOperation.addDependency(amountOutWrapper.targetOperation)

        return amountOutWrapper.insertingTail(operation: mappingOperation)
    }
}
