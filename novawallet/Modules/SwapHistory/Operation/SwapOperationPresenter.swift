import Foundation
import Foundation_iOS

final class SwapOperationPresenter {
    weak var view: SwapOperationViewProtocol?
    let wireframe: SwapOperationWireframeProtocol
    let interactor: SwapHistoryInteractorInputProtocol
    let viewModelFactory: SwapOperationViewModelFactoryProtocol
    let recordId: UUID
    let wallet: MetaAccountModel
    let supportURL: URL

    private weak var routeContext: SwapOperationContextObservable?
    private var record: SwapHistoryRecord?
    private var chains: [ChainModel.Id: ChainModel] = [:]
    private var prices: SwapHistoryPrices?
    private var isStatusConnectionLost = false

    init(
        interactor: SwapHistoryInteractorInputProtocol,
        wireframe: SwapOperationWireframeProtocol,
        viewModelFactory: SwapOperationViewModelFactoryProtocol,
        recordId: UUID,
        wallet: MetaAccountModel,
        supportURL: URL,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.recordId = recordId
        self.wallet = wallet
        self.supportURL = supportURL
        self.localizationManager = localizationManager
    }
}

private extension SwapOperationPresenter {
    var context: SwapOperationContext? {
        guard
            let record,
            let payAsset = chainAsset(for: record.payChainAssetId),
            let receiveAsset = chainAsset(for: record.receiveChainAssetId) else {
            return nil
        }

        let depositAsset = record.order.flatMap { chainAsset(for: $0.payAsset) } ?? payAsset

        return SwapOperationContext(
            record: record,
            payAsset: payAsset,
            receiveAsset: receiveAsset,
            feeAsset: chainAsset(for: record.feeChainAssetId),
            depositAsset: depositAsset,
            chains: chains,
            prices: prices,
            wallet: wallet,
            presentation: SwapOrderPresentation(
                record: record,
                receivePrecision: receiveAsset.asset.precision,
                depositPrecision: depositAsset.asset.precision,
                isConnectionLost: isStatusConnectionLost
            )
        )
    }

    func chainAsset(for chainAssetId: ChainAssetId) -> ChainAsset? {
        chains[chainAssetId.chainId]?.chainAsset(for: chainAssetId.assetId)
    }

    func updateView() {
        guard let context else {
            return
        }

        view?.didReceive(viewModel: viewModelFactory.createViewModel(from: context, locale: selectedLocale))
        routeContext?.state = .init(value: context)
    }

    func showRoute(from view: SwapOperationViewProtocol) {
        guard let context, context.record.routeGroup == .changeNow else { return }

        let observable = routeContext ?? SwapOperationContextObservable(state: .init(value: context))
        routeContext = observable
        wireframe.showRoute(from: view, context: observable)
    }

    func showRate(from view: SwapOperationViewProtocol) {
        if record?.routeGroup == .changeNow {
            wireframe.showExchangerRateInfo(from: view)
        } else {
            wireframe.showRateInfo(from: view, commissionRate: nil)
        }
    }

    func repeatOperation(with context: SwapOperationContext) {
        let prefill = SwapRepeatPrefill.resolve(
            routeKind: context.record.routeKind,
            payAsset: context.record.payChainAssetId,
            order: context.order,
            failedStepPayAsset: context.record.status == .failed ? context.record.legs.last?.failedStepPayAsset : nil
        )

        wireframe.showSwapSetup(from: view, state: createRepeatState(for: prefill, context: context))
    }

    func createRepeatState(for prefill: SwapRepeatPrefill, context: SwapOperationContext) -> SwapSetupInitState {
        if case let .fromAsset(chainAssetId) = prefill {
            let payAsset = chainAsset(for: chainAssetId)

            if payAsset != nil || context.order == nil {
                return SwapSetupInitState(payChainAsset: payAsset, receiveChainAsset: context.receiveAsset)
            }
        }

        return SwapSetupInitState(
            payChainAsset: context.payAsset,
            receiveChainAsset: context.receiveAsset,
            feeChainAsset: context.feeAsset,
            amount: context.record.amountIn.decimal(assetInfo: context.payAsset.assetDisplayInfo),
            direction: .sell
        )
    }
}

extension SwapOperationPresenter: SwapOperationPresenterProtocol {
    func setup() {
        interactor.setup()
    }

    func select(row: SwapOperationRow) {
        guard let view else {
            return
        }

        switch row {
        case .route:
            showRoute(from: view)
        case .rate:
            showRate(from: view)
        case .networkFee:
            wireframe.showFeeInfo(from: view)
        case .exchangeId:
            if let orderId = record?.order?.orderId {
                wireframe.copyValue(from: view, value: orderId, locale: selectedLocale)
            }
        case .account, .recipient, .depositAddress:
            if case let (address, chain?)? = context?.target(for: row) {
                wireframe.presentAccountOptions(from: view, address: address, chain: chain, locale: selectedLocale)
            }
        case .depositHash, .payoutHash, .refundHash:
            if case let (hash, chain)? = context?.target(for: row) {
                wireframe.presentTransactionHashOptions(
                    from: view,
                    transactionHash: hash,
                    explorers: chain?.explorers,
                    locale: selectedLocale
                )
            }
        }
    }

    func performAction() {
        guard let context, let view else {
            return
        }

        switch viewModelFactory.createViewModel(from: context, locale: selectedLocale).action {
        case .repeatOperation:
            repeatOperation(with: context)
        case .contactSupport:
            wireframe.showWeb(url: supportURL, from: view, style: .automatic)
        case .none:
            break
        }
    }
}

extension SwapOperationPresenter: SwapHistoryInteractorOutputProtocol {
    func didReceive(model: SwapHistoryModel) {
        guard let record = model.records.first(where: { $0.localId == recordId }) else {
            return
        }

        self.record = record
        chains = model.chains
        updateView()
    }

    func didReceive(prices: SwapHistoryPrices) {
        self.prices = prices
        updateView()
    }

    func didReceive(lostOrderIds: Set<UUID>) {
        isStatusConnectionLost = lostOrderIds.contains(recordId)
        updateView()
    }
}

extension SwapOperationPresenter: Localizable {
    func applyLocalization() {
        if let view, view.isSetup {
            updateView()
        }
    }
}

private extension SwapOperationContext {
    func target(for row: SwapOperationRow) -> (String, ChainModel?)? {
        switch row {
        case .account:
            return wallet.fetch(for: payAsset.chain.accountRequest())?.toAddress().map { ($0, payAsset.chain) }
        case .recipient:
            return order.map { ($0.payoutAddress, receiveAsset.chain) }
        case .depositAddress:
            return order.map { ($0.depositAddress, depositAsset.chain) }
        case .depositHash:
            return depositTxHash.map { ($0.hash, chains[$0.chainId]) }
        case .payoutHash:
            return order?.tracked.payoutTxHash.map { ($0, receiveAsset.chain) }
        case .refundHash:
            return order.flatMap { order in
                order.tracked.refundTxHash.map { ($0, chains[order.payAsset.chainId]) }
            }
        case .rate, .route, .networkFee, .exchangeId:
            return nil
        }
    }
}
