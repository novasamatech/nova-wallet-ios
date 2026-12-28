import Foundation
import Operation_iOS

struct TransactionSubmissionGuard {
    struct Rejected: Error {}

    let refreshIfNeeded: () throws -> CompoundOperationWrapper<Void>
    let isValid: () -> Bool

    func check() throws {
        guard isValid() else {
            throw Rejected()
        }
    }

    func verifying<T>(
        _ signed: CompoundOperationWrapper<T>,
        operationQueue: OperationQueue
    ) -> CompoundOperationWrapper<T> {
        let verification = OperationCombiningService<Void>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            _ = try signed.targetOperation.extractNoCancellableResultData()
            return try refreshIfNeeded()
        }

        verification.addDependency(wrapper: signed)

        let result = ClosureOperation<T> {
            try verification.targetOperation.extractNoCancellableResultData()
            try check()

            return try signed.targetOperation.extractNoCancellableResultData()
        }

        result.addDependency(verification.targetOperation)

        return verification
            .insertingHead(operations: signed.allOperations)
            .insertingTail(operation: result)
    }
}
