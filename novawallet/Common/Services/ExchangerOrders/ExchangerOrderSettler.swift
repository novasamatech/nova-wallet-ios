import Foundation
import NovaModuleSeam
import Operation_iOS

final class ExchangerOrderSettler {
    let store: SwapHistoryStoreProtocol
    let eventCenter: EventCenterProtocol
    let visibilityWriter: AssetVisibilityWriting
    private let output: ExchangerOrderSettlementOutput
    let operationQueue: OperationQueue
    let timeProvider: () -> Date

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
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        let analytics = ExchangerSettlementAnalytics(chainRegistry: chainRegistry, operationQueue: operationQueue)
        output = ExchangerOrderSettlementOutputSeam(
            ExchangerOrderSettlementLogger(logger: logger),
            scope: ModuleSeamScope(observer: analytics),
            role: .anchor
        )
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

        let wrapper = markWrapper.insertingHead(operations: recordWrapper.allOperations)

        execute(wrapper: wrapper, inOperationQueue: operationQueue, runningCallbackIn: nil) { [output] result in
            output.didFinishSettlement(for: recordId, result: result)
        }
    }
}

private extension ExchangerOrderSettler {
    func handleFinal(of record: SwapHistoryRecord, order: ExchangerOrderRecord) {
        visibilityWriter.apply(
            event: .userInitiatedReceipt,
            metaId: record.metaId,
            ids: [order.state == .completed ? record.receiveChainAssetId : order.payAsset],
            runningCallbackIn: nil,
            completion: nil
        )

        eventCenter.notify(with: SwapExecutionFinished(chainIds: record.balanceChainIds))
    }
}

@ModuleSeam
protocol ExchangerOrderSettlementOutput: AnyObject {
    func didFinishSettlement(for recordId: UUID, result: Result<SwapHistoryRecord?, Error>)
}

private final class ExchangerOrderSettlementLogger: ExchangerOrderSettlementOutput {
    private let logger: LoggerProtocol

    init(logger: LoggerProtocol) {
        self.logger = logger
    }

    func didFinishSettlement(for recordId: UUID, result: Result<SwapHistoryRecord?, Error>) {
        switch result {
        case let .success(record):
            if let order = record?.order {
                logger.debug("Exchanger record \(recordId): final \(order.state)")
            }
        case let .failure(error):
            logger.error("Exchanger record \(recordId): final hook failed \(error)")
        }
    }
}

extension ExchangerOrderSettlementOutputSeam: ExchangerOrderSettlementOutputForwarding {}
