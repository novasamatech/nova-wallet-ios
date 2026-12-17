import Foundation
import Foundation_iOS

struct SwapHistoryViewFactory {
    static func createView(flowState: SwapTokensFlowStateProtocol) -> SwapHistoryViewProtocol? {
        guard
            let currencyManager = CurrencyManager.shared,
            let metaId = SelectedWalletSettings.shared.value?.metaId else {
            return nil
        }

        let interactor = SwapHistoryInteractor(
            itemsObserver: SwapHistoryItemsObserver(
                subscriptionFactory: SwapHistorySubscriptionFactory.shared,
                logger: Logger.shared
            ),
            orderTracker: ExchangerOrderTracker.shared,
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            metaId: metaId,
            priceLocalSubscriptionFactory: PriceProviderFactory.shared,
            currencyManager: currencyManager
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)

        let presenter = SwapHistoryPresenter(
            interactor: interactor,
            wireframe: SwapHistoryWireframe(flowState: flowState),
            viewModelFactory: SwapHistoryViewModelFactory(
                balanceViewModelFactoryFacade: BalanceViewModelFactoryFacade(
                    priceAssetInfoFactory: priceAssetInfoFactory
                )
            ),
            localizationManager: LocalizationManager.shared
        )

        let view = SwapHistoryViewController(presenter: presenter, localizationManager: LocalizationManager.shared)

        presenter.view = view
        interactor.presenter = presenter

        return view
    }
}
