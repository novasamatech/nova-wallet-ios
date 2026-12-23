import Foundation
import Foundation_iOS
import Operation_iOS
import NovaAnalytics
import NovaModuleSeam

struct SwapSetupViewFactory {
    static func createView(
        state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        source: SwapSource,
        swapCompletionClosure: SwapCompletionClosure?,
        pushedFrom originView: ControllerBackedProtocol? = nil
    ) -> SwapSetupViewProtocol? {
        SwapExecutionPresentedFlowHandler(
            flowState: state,
            completionClosure: swapCompletionClosure,
            originView: originView
        ).createForm(initState: initState, visit: .init(source: source))
    }

    static func createView(
        state: SwapTokensFlowStateProtocol,
        initState: SwapSetupInitState,
        visit: SwapSetupVisit,
        placement: SwapSetupPlacement,
        flowHandler: SwapExecutionFlowHandling,
        inputOwner: SwapSetupModuleInputOwnerProtocol? = nil
    ) -> SwapSetupViewProtocol? {
        guard
            let currencyManager = CurrencyManager.shared,
            let selectedWallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        let priceInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)
        let balanceViewModelFactoryFacade = BalanceViewModelFactoryFacade(priceAssetInfoFactory: priceInfoFactory)

        let interactor = createInteractor(for: state, selectedWallet: selectedWallet, currencyManager: currencyManager)

        let wireframe = createWireframe(state: state, flowHandler: flowHandler, visit: visit)

        let priceDiffModelFactory = SwapPriceDifferenceModelFactory(config: .defaultConfig)
        let percentFormatter = NumberFormatter.percentSingle.localizableResource()

        let viewModelFactory = createViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            priceInfoFactory: priceInfoFactory,
            priceDiffModelFactory: priceDiffModelFactory,
            percentFormatter: percentFormatter
        )

        let dataValidatingFactory = SwapDataValidatorFactory(
            presentable: wireframe,
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            percentFormatter: percentFormatter
        )

        let analytics = SwapSetupAnalytics(
            visit: visit, placement: placement,
            initialPair: initState,
            prices: state.priceStore
        )
        let scope = ModuleSeamScope(observer: analytics)

        let presenter = SwapSetupPresenter(
            initState: initState,
            interactor: SwapSetupInteractorInputProtocolSeam(interactor, scope: scope, role: .member),
            wireframe: wireframe,
            confirmation: SwapConfirmationPresentingSeam(wireframe, scope: scope, role: .member),
            viewModelFactory: viewModelFactory,
            priceDiffModelFactory: priceDiffModelFactory,
            dataValidatingFactory: dataValidatingFactory,
            priceStore: state.priceStore,
            localizationManager: LocalizationManager.shared,
            selectedWallet: selectedWallet,
            slippageConfig: .defaultConfig,
            placement: placement,
            logger: Logger.shared
        )

        guard let view = createViewController(for: presenter, scope: scope) else { return nil }

        let outputSeam = SwapSetupInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)
        analytics.source = presenter
        interactor.basePresenter = outputSeam
        dataValidatingFactory.view = view
        inputOwner?.swapSetupModule = presenter

        return view
    }

    private static func createViewController(
        for presenter: SwapSetupPresenter,
        scope: ModuleSeamScope
    ) -> SwapSetupViewController? {
        guard let chartView = createChartView(for: presenter, scope: scope) else { return nil }

        let view = SwapSetupViewController(
            presenter: SwapSetupPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            chartViewProvider: chartView,
            placement: presenter.placement,
            applicationHandler: ApplicationHandler(),
            localizationManager: LocalizationManager.shared
        )

        let viewSeam = SwapSetupViewProtocolSeam(view, scope: scope, role: .weakMember)
        presenter.view = viewSeam

        return view
    }

    private static func createWireframe(
        state: SwapTokensFlowStateProtocol,
        flowHandler: SwapExecutionFlowHandling,
        visit: SwapSetupVisit
    ) -> SwapSetupWireframe {
        SwapSetupWireframe(
            state: state,
            tokenSelectionFlow: SwapTokenSelectFlow(state: state, formReloader: flowHandler, visit: visit),
            flowHandler: flowHandler
        )
    }

    private static func createViewModelFactory(
        balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol,
        priceInfoFactory: PriceAssetInfoFactoryProtocol,
        priceDiffModelFactory: SwapPriceDifferenceModelFactoryProtocol,
        percentFormatter: LocalizableResource<NumberFormatter>
    ) -> SwapsSetupViewModelFactory {
        let issuesViewModelFactory = SwapIssueViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade
        )

        return SwapsSetupViewModelFactory(
            balanceViewModelFactoryFacade: balanceViewModelFactoryFacade,
            priceAssetInfoFactory: priceInfoFactory,
            issuesViewModelFactory: issuesViewModelFactory,
            networkViewModelFactory: NetworkViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            priceDifferenceModelFactory: priceDiffModelFactory,
            percentFormatter: percentFormatter
        )
    }

    private static func createInteractor(
        for flowState: SwapTokensFlowStateProtocol,
        selectedWallet: MetaAccountModel,
        currencyManager: CurrencyManagerProtocol
    ) -> SwapSetupInteractor {
        flowState.updateWallet(selectedWallet)

        let chainRegistry = ChainRegistryFacade.sharedRegistry
        let operationQueue = OperationManagerFacade.sharedDefaultQueue

        let assetStorageFactory = AssetStorageInfoOperationFactory(
            chainRegistry: chainRegistry,
            operationQueue: operationQueue
        )

        let interactor = SwapSetupInteractor(
            state: flowState,
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            assetStorageFactory: assetStorageFactory,
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
            storageRepository: SubstrateRepositoryFactory().createChainStorageItemRepository(),
            chartSession: SwapPriceChartSession.shared,
            historyItemsObserver: SwapHistoryItemsObserver(
                subscriptionFactory: SwapHistorySubscriptionFactory.shared,
                logger: Logger.shared
            ),
            currencyManager: currencyManager,
            priceRefreshProvider: PriceProviderFactory.shared,
            selectedWallet: selectedWallet,
            operationQueue: operationQueue,
            logger: Logger.shared
        )

        return interactor
    }

    private static func createChartView(
        for presenter: SwapSetupPresenter,
        scope: ModuleSeamScope
    ) -> AssetPriceChartCompactProviderProtocol? {
        guard let currencyManager = CurrencyManager.shared else { return nil }

        let params = AssetPriceChartViewFactory.Params(
            asset: nil,
            periods: [.day, .week, .month, .year, .allTime],
            selectedPeriod: SwapPriceChartSession.shared.selectedPeriod,
            placeholder: LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.swapsSetupChartPlaceholder()
            },
            locale: LocalizationManager.shared.selectedLocale,
            currency: currencyManager.selectedCurrency
        )

        return AssetPriceChartViewFactory.createCompactView(
            output: AssetPriceChartModuleOutputProtocolSeam(presenter, scope: scope, role: .member),
            inputOwner: presenter,
            params: params
        )
    }
}
