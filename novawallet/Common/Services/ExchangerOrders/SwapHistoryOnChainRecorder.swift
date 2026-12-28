import Foundation
import Operation_iOS

protocol SwapHistoryOnChainRecording: AnyObject {
    func recordSubmission(
        of fee: AssetExchangeFee,
        networkFee: Balance?,
        metaId: MetaAccountModel.Id?
    ) -> SwapHistoryRecord?
    func recordProgress(
        _ progress: AssetExchangeExecutionProgress,
        of record: SwapHistoryRecord?,
        fee: AssetExchangeFee
    ) -> SwapHistoryRecord?
    func recordCompletion(of record: SwapHistoryRecord?, amountIn: Balance?, amountOut: Balance?)
    func recordSpend(of recordId: UUID, amountIn: Balance)
    func recordDelayedSubmission(of record: SwapHistoryRecord?, txHash: ExtrinsicHash)
    func recordFailure(
        of record: SwapHistoryRecord?,
        failure: AssetExchangeOperationFailure,
        fee: AssetExchangeFee,
        operationIndex: Int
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

    func recordProgress(
        _ progress: AssetExchangeExecutionProgress,
        of record: SwapHistoryRecord?,
        fee: AssetExchangeFee
    ) -> SwapHistoryRecord? {
        guard var record, case let .executed(operationIndex, txHash, amountIn) = progress else {
            return record
        }

        let measuredAmountIn = operationIndex == 0 ? amountIn : nil
        record.amountIn = measuredAmountIn ?? record.amountIn
        record.appendTxHash(txHash, fee: fee, operationIndex: operationIndex)
        save(record, measuredAmountIn: measuredAmountIn)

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

    func recordDelayedSubmission(of record: SwapHistoryRecord?, txHash: ExtrinsicHash) {
        guard var record else {
            return
        }

        record.txHashes.append(
            SwapHistoryTxHash(chainId: record.payChainAssetId.chainId, hash: txHash, kind: .delayed)
        )
        save(record)
    }

    func recordFailure(
        of record: SwapHistoryRecord?,
        failure: AssetExchangeOperationFailure,
        fee: AssetExchangeFee,
        operationIndex: Int
    ) {
        guard var record else {
            return
        }

        let txHash = failure.submittedTxHash

        if txHash == nil, operationIndex == 0, failure.error.leavesSwapUnsigned {
            write(store.createRecordDeleteWrapper(for: record.localId), for: record.localId)
            return
        }

        record.status = .failed

        if let txHash {
            record.appendTxHash(txHash, fee: fee, operationIndex: operationIndex, kind: .failed)
        } else if
            operationIndex > 0,
            record.routeKind == .mixed,
            record.order == nil,
            failure.error as? SigningWrapperError == .pinCheckNotPassed,
            let edge = fee.firstEdge(ofOperation: operationIndex),
            edge.type == .exchanger,
            let index = record.legs.firstIndex(where: { $0.label == .exchange }) {
            record.legs[index].failedStepPayAsset = edge.origin
        }

        save(record)
    }
}

private extension SwapHistoryOnChainRecorder {
    func save(_ record: SwapHistoryRecord, measuredAmountIn: Balance? = nil) {
        let wrapper = store.createRunSaveWrapper(for: record, measuredAmountIn: measuredAmountIn)
        write(wrapper, for: record.localId)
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
        var legs = edges.map { SwapHistoryLeg(assetOut: $0.destination, label: .init(edgeType: $0.type)) }

        if let operations, fee.operationFees.count == operations.operations.count {
            for (index, operationFee) in fee.operationFees.enumerated() {
                if let edge = operations.indexByEdge.firstIndex(of: index) {
                    legs[edge].networkFees = operationFee.groupedAmountByAsset()
                }
            }
        }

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
            legs: legs
        )
    }
}

private extension SwapHistoryRecord {
    mutating func appendTxHash(
        _ txHash: ExtrinsicHash,
        fee: AssetExchangeFee,
        operationIndex: Int,
        kind: SwapHistoryTxHash.Kind? = nil
    ) {
        guard let chainId = fee.firstEdge(ofOperation: operationIndex)?.origin.chainId else {
            return
        }

        txHashes.append(SwapHistoryTxHash(chainId: chainId, hash: txHash, kind: kind))
    }
}

extension AssetExchangeFee {
    fileprivate func firstEdge(ofOperation operationIndex: Int) -> AnyAssetExchangeEdge? {
        let indexByEdge = try? AssetExchangeMetaOperationFactory().createMetaOperations(for: route).indexByEdge

        return indexByEdge?.firstIndex(of: operationIndex).map { route.items[$0].edge }
    }

    func assetsToReveal(after failure: AssetExchangeOperationFailure, at operationIndex: Int) -> Set<ChainAssetId> {
        guard
            failure.submittedTxHash != nil || operationIndex > 0,
            let edge = firstEdge(ofOperation: operationIndex) else {
            return []
        }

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
