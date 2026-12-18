import Foundation
import Foundation_iOS
import Keystore_iOS

enum SwapTokenSelectViewFactory {
    static func createView(
        state: SwapTokensFlowStateProtocol,
        side: SwapTokenSelectionSide,
        context: SwapTokenSelectionContext,
        completion: @escaping (SwapTokenSelectionResult) -> Void,
        accountAddedCompletion: @escaping (SwapTokenSelectionResult) -> Void
    ) -> SwapTokenSelectViewProtocol? {
        guard
            let currencyManager = CurrencyManager.shared,
            let wallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        let interactor = SwapTokenSelectInteractor(
            state: state,
            side: side,
            counterpart: context.counterpart,
            networksStore: SwapTokenSelectNetworksStore(settingsManager: SettingsManager.shared),
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)

        let viewModelFactory = SwapTokenSelectViewModelFactory(
            balanceViewModelFactoryFacade: BalanceViewModelFactoryFacade(
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            networkViewModelFactory: NetworkViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            formattingCache: AssetFormattingCache(factory: AssetBalanceFormatterFactory()),
            quantityFormatter: NumberFormatter.quantity.localizableResource()
        )

        let presenter = SwapTokenSelectPresenter(
            interactor: interactor,
            wireframe: SwapTokenSelectWireframe(),
            viewModelFactory: viewModelFactory,
            side: side,
            context: context,
            wallet: wallet,
            completion: completion,
            accountAddedCompletion: { result in
                guard side == .receive || SelectedWalletSettings.shared.value?.metaId == wallet.metaId else {
                    return
                }

                accountAddedCompletion(result)
            },
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = SwapTokenSelectViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared
        )

        presenter.view = view
        interactor.presenter = presenter

        return view
    }
}
