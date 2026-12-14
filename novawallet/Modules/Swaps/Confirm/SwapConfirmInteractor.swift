import UIKit
import Operation_iOS
import NovaCrypto
import BigInt

final class SwapConfirmInteractor: SwapBaseInteractor {
    let initState: SwapConfirmInitState
    let delayedExecutionProvider: WalletDelayedExecutionProviding
    let historyRecorder: SwapHistoryOnChainRecording
    let priceStore: AssetExchangePriceStoring

    var presenter: SwapConfirmInteractorOutProtocol? {
        get {
            basePresenter as? SwapConfirmInteractorOutProtocol
        }

        set {
            basePresenter = newValue
        }
    }

    init(
        state: SwapTokensFlowStateProtocol,
        initState: SwapConfirmInitState,
        chainRegistry: ChainRegistryProtocol,
        assetStorageFactory: AssetStorageInfoOperationFactoryProtocol,
        walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol,
        currencyManager: CurrencyManagerProtocol,
        selectedWallet: MetaAccountModel,
        historyRecorder: SwapHistoryOnChainRecording,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.initState = initState
        self.historyRecorder = historyRecorder
        priceStore = state.priceStore
        delayedExecutionProvider = state.setupWalletDelayedCallExecProvider()

        super.init(
            state: state,
            chainRegistry: chainRegistry,
            assetStorageFactory: assetStorageFactory,
            walletLocalSubscriptionFactory: walletLocalSubscriptionFactory,
            currencyManager: currencyManager,
            selectedWallet: selectedWallet,
            operationQueue: operationQueue,
            logger: logger
        )
    }

    override func setup() {
        super.setup()

        setPayChainAssetSubscriptions(initState.chainAssetIn)
        setReceiveChainAssetSubscriptions(initState.chainAssetOut)
        setFeeChainAssetSubscriptions(initState.feeChainAsset)
    }
}

extension SwapConfirmInteractor: SwapConfirmInteractorInputProtocol {
    func initiateSwapSubmission(of model: SwapExecutionModel) {
        guard delayedExecutionProvider.getCurrentState().executesCallWithDelay(
            selectedWallet,
            chain: model.chainAssetIn.chain
        ) else {
            presenter?.didDecideMonitoredExecution(for: model)
            return
        }

        let historyRecord = historyRecorder.recordSubmission(
            of: model.fee,
            networkFee: model.totalFeeInFeeAsset(priceStore: priceStore),
            priceStore: priceStore,
            metaId: selectedWallet.metaId
        )
        let wrapper = assetsExchangeService.submitSingleOperationWrapper(using: model.fee)

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self, historyRecorder] result in
            switch result {
            case let .success(submission):
                historyRecorder.recordDelayedSubmission(of: historyRecord, txHash: submission.txHash)
            case let .failure(error):
                historyRecorder.recordFailure(
                    of: historyRecord,
                    failure: AssetExchangeOperationFailure(wrapping: error),
                    fee: model.fee,
                    operationIndex: 0
                )
            }

            self?.presenter?.didCompleteSwapSubmission(with: result)
        }
    }
}
