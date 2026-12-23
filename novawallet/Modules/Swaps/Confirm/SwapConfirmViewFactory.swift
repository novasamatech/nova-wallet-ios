import Foundation
import Foundation_iOS
import Operation_iOS
import Keystore_iOS
import NovaModuleSeam

struct SwapConfirmViewFactory {
    static func createView(
        initState: SwapConfirmInitState,
        flowState: SwapTokensFlowStateProtocol,
        flowHandler: SwapExecutionFlowHandling,
        onReturn: @escaping () -> Void
    ) -> SwapConfirmViewProtocol? {
        guard let currencyManager = CurrencyManager.shared, let wallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        guard let interactor = createInteractor(
            wallet: wallet,
            initState: initState,
            flowState: flowState
        ) else {
            return nil
        }

        let wireframe = SwapConfirmWireframe(flowState: flowState, flowHandler: flowHandler, onReturn: onReturn)

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)
        let balanceViewModelFactoryFacade = BalanceViewModelFactoryFacade(
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let priceDiffModelFactory = SwapPriceDifferenceModelFactory(config: .defaultConfig)
        let percentFormatter = NumberFormatter.percentSingle.localizableResource()

        let viewModelFactory = SwapDetailsViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            priceAssetInfoFactory: priceAssetInfoFactory,
            networkViewModelFactory: NetworkViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            priceDifferenceModelFactory: priceDiffModelFactory,
            percentFormatter: percentFormatter
        )

        let dataValidatingFactory = SwapDataValidatorFactory(
            presentable: wireframe,
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            percentFormatter: percentFormatter,
            exchangerRateBand: .standard
        )

        let analytics = SwapConfirmAnalytics(initState: initState, prices: flowState.priceStore)
        let scope = ModuleSeamScope(observer: analytics)

        let presenter = SwapConfirmPresenter(
            interactor: SwapConfirmInteractorInputProtocolSeam(interactor, scope: scope, role: .member),
            wireframe: wireframe,
            initState: initState,
            selectedWallet: wallet,
            viewModelFactory: viewModelFactory,
            priceDifferenceFactory: priceDiffModelFactory,
            priceStore: flowState.priceStore,
            slippageBounds: .init(config: SlippageConfig.defaultConfig),
            exchangerDependencies: createExchangerDependencies(),
            dataValidatingFactory: dataValidatingFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = SwapConfirmViewController(
            presenter: SwapConfirmPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            localizationManager: LocalizationManager.shared
        )

        let outputSeam = SwapConfirmInteractorOutProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = view
        dataValidatingFactory.view = view
        interactor.presenter = outputSeam

        return view
    }

    private static func createExchangerDependencies() -> SwapConfirmExchangerDependencies {
        SwapConfirmExchangerDependencies(
            settingsManager: SettingsManager.shared,
            termsURL: ApplicationConfig.shared.exchangerTermsURL
        )
    }

    private static func createInteractor(
        wallet: MetaAccountModel,
        initState: SwapConfirmInitState,
        flowState: SwapTokensFlowStateProtocol
    ) -> SwapConfirmInteractor? {
        let chainRegistry = ChainRegistryFacade.sharedRegistry

        guard let currencyManager = CurrencyManager.shared else {
            return nil
        }

        let operationQueue = OperationManagerFacade.sharedDefaultQueue

        let assetStorageFactory = AssetStorageInfoOperationFactory(
            chainRegistry: chainRegistry,
            operationQueue: operationQueue
        )

        let interactor = SwapConfirmInteractor(
            state: flowState,
            initState: initState,
            chainRegistry: chainRegistry,
            assetStorageFactory: assetStorageFactory,
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
            currencyManager: currencyManager,
            selectedWallet: wallet,
            historyRecorder: SwapHistoryOnChainRecorder.shared,
            operationQueue: operationQueue,
            logger: Logger.shared
        )

        return interactor
    }
}
