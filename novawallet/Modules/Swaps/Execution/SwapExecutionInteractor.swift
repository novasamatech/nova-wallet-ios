import UIKit

final class SwapExecutionInteractor {
    weak var presenter: SwapExecutionInteractorOutputProtocol?

    let assetsExchangeService: AssetsExchangeServiceProtocol
    let priceStore: AssetExchangePriceStoring
    let chainAssetOut: ChainAsset
    let selectedWalletSettings: SelectedWalletSettings
    let visibilityWriter: AssetVisibilityWriting
    let osMediator: OperatingSystemMediating
    let eventCenter: EventCenterProtocol
    let historyRecorder: SwapHistoryOnChainRecording
    let itemsObserver: SwapHistoryItemsObserving
    let orderTracker: ExchangerOrderTracking
    let operationQueue: OperationQueue

    private var startedOperationIndex = 0

    init(
        assetsExchangeService: AssetsExchangeServiceProtocol,
        priceStore: AssetExchangePriceStoring,
        chainAssetOut: ChainAsset,
        selectedWalletSettings: SelectedWalletSettings,
        visibilityWriter: AssetVisibilityWriting,
        osMediator: OperatingSystemMediating,
        eventCenter: EventCenterProtocol,
        historyRecorder: SwapHistoryOnChainRecording,
        itemsObserver: SwapHistoryItemsObserving,
        orderTracker: ExchangerOrderTracking,
        operationQueue: OperationQueue
    ) {
        self.assetsExchangeService = assetsExchangeService
        self.priceStore = priceStore
        self.chainAssetOut = chainAssetOut
        self.selectedWalletSettings = selectedWalletSettings
        self.visibilityWriter = visibilityWriter
        self.osMediator = osMediator
        self.eventCenter = eventCenter
        self.historyRecorder = historyRecorder
        self.itemsObserver = itemsObserver
        self.orderTracker = orderTracker
        self.operationQueue = operationQueue
    }

    deinit {
        itemsObserver.stop()
        orderTracker.stopObserving(by: self)
        orderTracker.lostConnectionOrders.removeObserver(by: self)
    }
}

extension SwapExecutionInteractor: SwapExecutionInteractorInputProtocol {
    // swiftlint:disable:next function_body_length
    func submit(using estimation: AssetExchangeFee, networkFee: Balance?) {
        let initiatingMetaId = selectedWalletSettings.value?.metaId
        var historyRecord = historyRecorder.recordSubmission(
            of: estimation,
            networkFee: networkFee,
            priceStore: priceStore,
            metaId: initiatingMetaId
        )
        var runOperationIndex = 0

        osMediator.disableScreenSleep()

        let wrapper = assetsExchangeService.submit(
            using: estimation,
            networkFee: networkFee,
            runSwapRecordId: historyRecord?.localId,
            notifyingIn: .main
        ) { [weak self, historyRecorder] progress in
            historyRecord = historyRecorder.recordProgress(progress, of: historyRecord, fee: estimation)

            if case let .started(newOperationIndex) = progress {
                runOperationIndex = newOperationIndex
                self?.startedOperationIndex = newOperationIndex
                self?.presenter?.didStartExecution(for: newOperationIndex)
            }
        }

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self, historyRecorder, visibilityWriter] result in
            self?.osMediator.enableScreenSleep()

            switch result {
            case let .success(outcome):
                if case let .completed(amountOut) = outcome {
                    historyRecorder.recordCompletion(of: historyRecord, amountOut: amountOut)
                }

                self?.handle(outcome: outcome, for: estimation, initiatingMetaId: initiatingMetaId)
            case let .failure(error):
                let failure = AssetExchangeOperationFailure(wrapping: error)
                historyRecorder.recordFailure(
                    of: historyRecord,
                    failure: failure,
                    fee: estimation,
                    operationIndex: runOperationIndex
                )
                Self.revealFailedOperationPayAsset(
                    of: estimation,
                    failedAt: runOperationIndex,
                    failure: failure,
                    for: initiatingMetaId,
                    using: visibilityWriter
                )
                self?.notifyFailedExecutionIfSubmitted(for: estimation, failure: failure)
                self?.presenter?.didFailExecution(with: failure)
            }
        }
    }
}

// MARK: Private

private extension SwapExecutionInteractor {
    func handle(
        outcome: AssetExchangeExecutionOutcome,
        for estimation: AssetExchangeFee,
        initiatingMetaId: MetaAccountModel.Id?
    ) {
        switch outcome {
        case let .completed(amountOut):
            revealChainAssetOut(for: initiatingMetaId)
            notifyExecutionFinished(for: estimation)
            presenter?.didCompleteFullExecution(received: amountOut)
        case let .handedOff(recordId, _):
            notifyExecutionFinished(for: estimation)
            presenter?.didHandOff(to: recordId)
            observeOrder(of: recordId, metaId: initiatingMetaId)
        }
    }

    func observeOrder(of recordId: UUID, metaId: MetaAccountModel.Id?) {
        if let metaId {
            itemsObserver.start(for: metaId) { [weak self] records in
                if let record = records.first(where: { $0.localId == recordId }), record.order != nil {
                    self?.presenter?.didReceive(record: record)
                }
            }
        }

        orderTracker.observe(recordId, by: self)

        orderTracker.lostConnectionOrders.addObserver(
            with: self,
            sendStateOnSubscription: true,
            queue: .main
        ) { [weak self] _, lostIds in
            self?.presenter?.didReceiveStatusConnection(isLost: lostIds.contains(recordId))
        }
    }

    func revealChainAssetOut(for metaId: MetaAccountModel.Id?) {
        guard let metaId else {
            return
        }

        visibilityWriter.apply(
            event: .userInitiatedReceipt,
            metaId: metaId,
            ids: [chainAssetOut.chainAssetId],
            runningCallbackIn: nil,
            completion: nil
        )
    }

    func notifyExecutionFinished(for estimation: AssetExchangeFee) {
        let chainIds = estimation.route.items.reduce(into: Set([estimation.feeAssetId.chainId])) { chainIds, item in
            chainIds.insert(item.edge.origin.chainId)
            chainIds.insert(item.edge.destination.chainId)
        }

        eventCenter.notify(with: SwapExecutionFinished(chainIds: chainIds))
    }

    func notifyFailedExecutionIfSubmitted(for estimation: AssetExchangeFee, failure: AssetExchangeOperationFailure) {
        guard failure.submittedTxHash != nil || startedOperationIndex > 0 else {
            return
        }

        notifyExecutionFinished(for: estimation)
    }

    static func revealFailedOperationPayAsset(
        of estimation: AssetExchangeFee,
        failedAt operationIndex: Int,
        failure: AssetExchangeOperationFailure,
        for metaId: MetaAccountModel.Id?,
        using visibilityWriter: AssetVisibilityWriting
    ) {
        guard
            failure.submittedTxHash != nil || operationIndex > 0,
            let metaId,
            let payAsset = estimation.payAsset(ofOperation: operationIndex) else {
            return
        }

        visibilityWriter.apply(
            event: .userInitiatedReceipt,
            metaId: metaId,
            ids: [payAsset],
            runningCallbackIn: nil,
            completion: nil
        )
    }
}
