import Foundation
import Foundation_iOS
import NovaModuleSeam

struct SwapExecutionViewFactory {
    static func createView(
        for model: SwapExecutionModel,
        flowState: SwapTokensFlowStateProtocol,
        flowHandler: SwapExecutionFlowHandling
    ) -> SwapExecutionViewProtocol? {
        guard let currencyManager = CurrencyManager.shared else { return nil }

        let interactor = SwapExecutionInteractor(
            assetsExchangeService: flowState.setupAssetExchangeService(),
            chainAssetOut: model.chainAssetOut,
            selectedWalletSettings: SelectedWalletSettings.shared,
            visibilityWriter: AssetVisibilityWriter.shared,
            osMediator: OperatingSystemMediator(),
            eventCenter: EventCenter.shared,
            historyRecorder: SwapHistoryOnChainRecorder.shared,
            itemsObserver: createItemsObserver(),
            orderTracker: ExchangerOrderTracker.shared,
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )

        let wireframe = SwapExecutionWireframe(
            flowState: flowState,
            flowHandler: flowHandler,
            supportURL: ApplicationConfig.shared.changeNowSupportURL
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)
        let balanceViewModelFactoryFacade = BalanceViewModelFactoryFacade(priceAssetInfoFactory: priceAssetInfoFactory)

        let priceDiffModelFactory = SwapPriceDifferenceModelFactory(config: .defaultConfig)
        let percentFormatter = NumberFormatter.percentSingle.localizableResource()

        let detailsViewModelFactory = SwapDetailsViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            priceAssetInfoFactory: priceAssetInfoFactory,
            networkViewModelFactory: NetworkViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            priceDifferenceModelFactory: priceDiffModelFactory,
            percentFormatter: percentFormatter
        )

        let analytics = SwapExecutionAnalytics(model: model, prices: flowState.priceStore)
        let scope = ModuleSeamScope(observer: analytics)

        let presenter = SwapExecutionPresenter(
            model: model,
            interactor: SwapExecutionInteractorInputProtocolSeam(interactor, scope: scope, role: .member),
            wireframe: wireframe,
            executionViewModelFactory: SwapExecutionViewModelFactory(),
            detailsViewModelFactory: detailsViewModelFactory,
            priceStore: flowState.priceStore,
            localizationManager: LocalizationManager.shared
        )

        let view = SwapExecutionViewController(
            presenter: SwapExecutionPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            localizationManager: LocalizationManager.shared
        )

        let outputSeam = SwapExecutionInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = view
        interactor.presenter = outputSeam

        return view
    }

    private static func createItemsObserver() -> SwapHistoryItemsObserving {
        SwapHistoryItemsObserver(subscriptionFactory: SwapHistorySubscriptionFactory.shared, logger: Logger.shared)
    }
}
