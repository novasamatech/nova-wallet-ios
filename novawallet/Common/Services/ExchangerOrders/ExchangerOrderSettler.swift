import Foundation
import Operation_iOS

final class ExchangerOrderSettler: AnalyticsTracking {
    let store: SwapHistoryStoreProtocol
    let eventCenter: EventCenterProtocol
    let visibilityWriter: AssetVisibilityWriting
    let chainRegistry: ChainRegistryProtocol
    let operationQueue: OperationQueue
    let timeProvider: () -> Date
    let logger: LoggerProtocol

    init(
        store: SwapHistoryStoreProtocol,
        eventCenter: EventCenterProtocol,
        visibilityWriter: AssetVisibilityWriting,
        chainRegistry: ChainRegistryProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> Date,
        logger: LoggerProtocol
    ) {
        self.store = store
        self.eventCenter = eventCenter
        self.visibilityWriter = visibilityWriter
        self.chainRegistry = chainRegistry
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        self.logger = logger
    }
}

extension ExchangerOrderSettler: ExchangerOrderSettling {
    func settle(_ recordId: UUID) {
        let recordWrapper = store.createRecordWrapper(for: recordId)

        let markWrapper = OperationCombiningService<SwapHistoryRecord?>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [weak self, store, timeProvider] in
            guard
                let record = try recordWrapper.targetOperation.extractNoCancellableResultData(),
                let order = record.order,
                order.state.isFinal,
                order.finalHandledAt == nil else {
                return .createWithResult(nil)
            }

            self?.handleFinal(of: record, order: order)

            return store.createFinalHandledSaveWrapper(for: recordId, at: timeProvider()).mapped { $0 ? record : nil }
        }

        markWrapper.addDependency(wrapper: recordWrapper)

        let wrapper = markWrapper
            .insertingHead(operations: recordWrapper.allOperations)
            .mapped { [weak self] record in record.map { self?.reportFinal(of: $0) } }

        execute(wrapper: wrapper, inOperationQueue: operationQueue, runningCallbackIn: nil) { [weak self] result in
            if case let .failure(error) = result {
                self?.logger.error("Exchanger record \(recordId): final hook failed \(error)")
            }
        }
    }
}

private extension ExchangerOrderSettler {
    func handleFinal(of record: SwapHistoryRecord, order: ExchangerOrderRecord) {
        logger.debug("Exchanger record \(record.localId): final \(order.state)")

        visibilityWriter.apply(
            event: .userInitiatedReceipt,
            metaId: record.metaId,
            ids: [order.state == .completed ? record.receiveChainAssetId : order.payAsset],
            runningCallbackIn: nil,
            completion: nil
        )

        eventCenter.notify(with: SwapExecutionFinished(chainIds: record.balanceChainIds))
    }

    func reportFinal(of record: SwapHistoryRecord) {
        guard let order = record.order else {
            return
        }

        let payWrapper = chainRegistry.asyncWaitChainAssetOrError(for: record.payChainAssetId)
        let receiveWrapper = chainRegistry.asyncWaitChainAssetOrError(for: record.receiveChainAssetId)

        let analyticsOperation = ClosureOperation<ExchangerOrderAnalytics> {
            ExchangerOrderAnalytics(
                record: record,
                payChainAsset: try payWrapper.targetOperation.extractNoCancellableResultData(),
                receiveChainAsset: try receiveWrapper.targetOperation.extractNoCancellableResultData()
            )
        }

        analyticsOperation.addDependency(payWrapper.targetOperation)
        analyticsOperation.addDependency(receiveWrapper.targetOperation)

        execute(
            wrapper: CompoundOperationWrapper(
                targetOperation: analyticsOperation,
                dependencies: payWrapper.allOperations + receiveWrapper.allOperations
            ),
            inOperationQueue: operationQueue,
            runningCallbackIn: nil
        ) { [weak self] result in
            let analytics = (try? result.get())
                ?? ExchangerOrderAnalytics(record: record, payChainAsset: nil, receiveChainAsset: nil)

            analytics.createFinalEvents(
                for: order,
                reportsSwapResult: order.localPhase != .depositFailed
            ).forEach { self?.trackAnalytics($0) }
        }
    }
}
