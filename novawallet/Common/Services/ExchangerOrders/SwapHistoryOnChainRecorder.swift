import Foundation
import Operation_iOS

protocol SwapHistoryOnChainRecording: AnyObject {
    func recordSubmission(
        of fee: AssetExchangeFee,
        networkFee: Balance?,
        metaId: MetaAccountModel.Id?
    ) -> SwapHistoryRecord?
    func recordCompletion(of record: SwapHistoryRecord?, amountIn: Balance?, amountOut: Balance?)
    func recordSpend(of recordId: UUID, amountIn: Balance)
    func recordDelayedSubmission(of record: SwapHistoryRecord?, txHash: String)
    func recordFailure(
        of record: SwapHistoryRecord?,
        failure: AssetExchangeOperationFailure,
        afterSubmittedSteps: Bool
    )
}

extension SwapHistoryOnChainRecording {
    func recordOutcome(_ outcome: AssetExchangeExecutionOutcome, of record: SwapHistoryRecord?) {
        switch outcome {
        case let .completed(amountOut, amountIn):
            recordCompletion(of: record, amountIn: amountIn, amountOut: amountOut)
        case let .handedOff(recordId, _, amountIn):
            if let amountIn, recordId == record?.localId {
                recordSpend(of: recordId, amountIn: amountIn)
            }
        }
    }
}

final class SwapHistoryOnChainRecorder {
    let store: SwapHistoryStoreProtocol
    let operationQueue: OperationQueue
    let timeProvider: () -> Date
    let logger: LoggerProtocol

    init(
        store: SwapHistoryStoreProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> Date = { Date() },
        logger: LoggerProtocol
    ) {
        self.store = store
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        self.logger = logger
    }
}

extension SwapHistoryOnChainRecorder: SwapHistoryOnChainRecording {
    func recordSubmission(
        of fee: AssetExchangeFee,
        networkFee: Balance?,
        metaId: MetaAccountModel.Id?
    ) -> SwapHistoryRecord? {
        guard let record = SwapHistoryRecord(
            onChainFee: fee,
            networkFee: networkFee,
            metaId: metaId,
            createdAt: timeProvider()
        ) else {
            return nil
        }

        save(record)

        return record
    }

    func recordSpend(of recordId: UUID, amountIn: Balance) {
        write(store.createSpentAmountSaveWrapper(for: recordId, amountIn: amountIn), for: recordId)
    }

    func recordCompletion(of record: SwapHistoryRecord?, amountIn: Balance?, amountOut: Balance?) {
        guard var record else {
            return
        }

        record.status = .completed
        record.amountIn = amountIn ?? record.amountIn
        record.amountOutActual = amountOut
        save(record)
    }

    func recordDelayedSubmission(of record: SwapHistoryRecord?, txHash: String) {
        guard var record else {
            return
        }

        record.txHashes = [txHash]
        save(record)
    }

    func recordFailure(
        of record: SwapHistoryRecord?,
        failure: AssetExchangeOperationFailure,
        afterSubmittedSteps: Bool
    ) {
        guard var record else {
            return
        }

        let txHash = failure.submittedTxHash

        if txHash == nil, !afterSubmittedSteps, failure.error.leavesSwapUnsigned {
            write(store.createRecordDeleteWrapper(for: record.localId), for: record.localId)
            return
        }

        record.status = .failed
        record.txHashes = txHash.map { [$0] } ?? []
        save(record)
    }
}

private extension SwapHistoryOnChainRecorder {
    func save(_ record: SwapHistoryRecord) {
        write(store.createRunSaveWrapper(for: record), for: record.localId)
    }

    func write(_ wrapper: CompoundOperationWrapper<Void>, for localId: UUID) {
        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: nil
        ) { [logger] result in
            if case let .failure(error) = result {
                logger.error("Swap history record \(localId) not written: \(error)")
            }
        }
    }
}

extension SwapHistoryRecord {
    init?(
        onChainFee fee: AssetExchangeFee,
        networkFee: Balance?,
        metaId: MetaAccountModel.Id?,
        createdAt: Date,
        localId: UUID = UUID()
    ) {
        let edges = fee.route.items.map(\.edge)

        guard
            let metaId,
            let firstEdge = edges.first,
            let lastEdge = edges.last,
            firstEdge.type != .exchanger else {
            return nil
        }

        let operations = try? AssetExchangeMetaOperationFactory().createMetaOperations(for: fee.route)
        let estimate = operations?.netAmountOut(commission: fee.commission) ?? fee.route.amountOut

        self.init(
            localId: localId,
            metaId: metaId,
            createdAt: createdAt,
            payChainAssetId: firstEdge.origin,
            receiveChainAssetId: lastEdge.destination,
            feeChainAssetId: fee.feeAssetId,
            amountIn: fee.route.amountIn,
            amountOutEstimate: estimate,
            networkFee: networkFee,
            routeKind: edges.contains(where: { $0.type == .exchanger }) ? .mixed : .onChain,
            legs: edges.map { SwapHistoryLeg(assetOut: $0.destination, label: .init(edgeType: $0.type)) }
        )
    }
}

extension AssetExchangeFee {
    func assetsToReveal(after failure: AssetExchangeOperationFailure, at operationIndex: Int) -> Set<ChainAssetId> {
        guard
            failure.submittedTxHash != nil || operationIndex > 0,
            let result = try? AssetExchangeMetaOperationFactory().createMetaOperations(for: route),
            let edgeIndex = result.indexByEdge.firstIndex(of: operationIndex) else {
            return []
        }

        let edge = route.items[edgeIndex].edge

        if
            edge.type == .crossChain,
            failure.submittedTxHash != nil,
            case XcmDepositMonitoringServiceError.timeout = failure.error {
            return [edge.origin, edge.destination]
        }

        return [edge.origin]
    }
}

private extension Error {
    var leavesSwapUnsigned: Bool {
        isSigningCancelled || isSigningClosed || isWatchOnlySigning || notSupportedSignerType != nil ||
            (self as? SigningWrapperError) == .pinCheckNotPassed
    }
}

extension SwapHistoryLeg.Label {
    init(edgeType: AssetExchangeEdgeType) {
        switch edgeType {
        case .assetHubSwap, .hydraSwap:
            self = .swap
        case .crossChain:
            self = .transfer
        case .exchanger:
            self = .exchange
        }
    }
}

extension SwapHistoryOnChainRecorder {
    static let shared = SwapHistoryOnChainRecorder(
        store: SwapHistoryStore(storageFacade: UserDataStorageFacade.shared),
        operationQueue: {
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            return queue
        }(),
        logger: Logger.shared
    )
}
