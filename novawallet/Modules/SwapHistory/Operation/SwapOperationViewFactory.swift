import Foundation
import Foundation_iOS

struct SwapOperationViewFactory {
    static func createView(recordId: UUID, flowState: SwapTokensFlowStateProtocol) -> SwapOperationViewProtocol? {
        guard
            let currencyManager = CurrencyManager.shared,
            let wallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        let interactor = SwapHistoryInteractor(
            recordId: recordId,
            itemsObserver: SwapHistoryItemsObserver(
                subscriptionFactory: SwapHistorySubscriptionFactory.shared,
                logger: Logger.shared
            ),
            orderTracker: ExchangerOrderTracker.shared,
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            metaId: wallet.metaId,
            priceLocalSubscriptionFactory: PriceProviderFactory.shared,
            currencyManager: currencyManager
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)
        let balanceViewModelFactoryFacade = BalanceViewModelFactoryFacade(priceAssetInfoFactory: priceAssetInfoFactory)

        let detailsViewModelFactory = SwapDetailsViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            priceAssetInfoFactory: priceAssetInfoFactory,
            networkViewModelFactory: NetworkViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            priceDifferenceModelFactory: SwapPriceDifferenceModelFactory(config: .defaultConfig),
            percentFormatter: NumberFormatter.percentSingle.localizableResource(),
            assetIconAppearance: .white
        )

        let presenter = SwapOperationPresenter(
            interactor: interactor,
            wireframe: SwapOperationWireframe(flowState: flowState),
            viewModelFactory: SwapOperationViewModelFactory(
                balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
                detailsViewModelFactory: detailsViewModelFactory
            ),
            recordId: recordId,
            wallet: wallet,
            supportURL: ApplicationConfig.shared.changeNowSupportURL,
            localizationManager: LocalizationManager.shared
        )

        let view = SwapOperationViewController(presenter: presenter, localizationManager: LocalizationManager.shared)

        presenter.view = view
        interactor.presenter = presenter

        return view
    }
}
