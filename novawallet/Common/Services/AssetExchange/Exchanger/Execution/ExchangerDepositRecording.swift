import Foundation
import Operation_iOS

struct ExchangerDepositRecording: AnalyticsTracking {
    let context: ExchangerExecutionContext

    func createRecordingWrapper(
        for outcome: ExchangerDepositOutcome,
        persisted: ExchangerPersistedOrder
    ) -> CompoundOperationWrapper<AssetExchangeStepOutcome> {
        let recordId = persisted.record.localId

        let (phase, txHash): (ExchangerLocalPhase, String?) = switch outcome {
        case let .sent(txHash), let .unconfirmed(txHash, _):
            (.handedOff, txHash)
        case let .failed(txHash, _):
            (.depositFailed, txHash)
        }

        if case let .unconfirmed(txHash, reason) = outcome {
            context.logger.warning("Exchanger record \(recordId): deposit may still land")
            context.logger.debug("Exchanger record \(recordId): deposit \(txHash) may still land \(reason)")
        }

        let saveWrapper = createSaveWrapper(for: recordId, phase: phase, txHash: txHash)

        let resultOperation = ClosureOperation<AssetExchangeStepOutcome> { [context] in
            if case let .failure(error) = saveWrapper.targetOperation.result {
                context.logger.error("Exchanger record \(recordId): deposit result not stored \(error)")
            }

            context.tracker.register(persisted.replacingDeposit(phase: phase, txHash: txHash))

            switch outcome {
            case .sent, .unconfirmed:
                trackAnalytics(persisted.analytics.depositSentEvent)

                return .handedOff(recordId)
            case let .failed(txHash, error):
                throw AssetExchangeOperationFailure(
                    stage: txHash.map { .submitted(txHash: $0) } ?? .notSubmitted,
                    error: error
                )
            }
        }

        resultOperation.addDependency(saveWrapper.targetOperation)

        return saveWrapper.insertingTail(operation: resultOperation)
    }
}

private extension ExchangerDepositRecording {
    func createSaveWrapper(
        for recordId: UUID,
        phase: ExchangerLocalPhase,
        txHash: String?
    ) -> CompoundOperationWrapper<Void> {
        let firstWrapper = context.store.createDepositSaveWrapper(for: recordId, phase: phase, txHash: txHash)

        let retryWrapper = OperationCombiningService<Void>.compoundNonOptionalWrapper(
            operationQueue: context.operationQueue
        ) { [context] in
            do {
                try firstWrapper.targetOperation.extractNoCancellableResultData()
                return .createWithResult(())
            } catch {
                context.logger.warning("Exchanger record \(recordId): \(phase) not saved, retrying \(error)")
                return context.store.createDepositSaveWrapper(for: recordId, phase: phase, txHash: txHash)
            }
        }

        retryWrapper.addDependency(wrapper: firstWrapper)

        return retryWrapper.insertingHead(operations: firstWrapper.allOperations)
    }
}
