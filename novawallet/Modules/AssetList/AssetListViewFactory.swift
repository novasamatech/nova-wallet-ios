import Foundation
import Foundation_iOS
import Keystore_iOS

struct AssetListViewFactory {
    static func createView(
        dAppMediator: DAppInteractionMediating,
        walletNotificationService: WalletNotificationServiceProtocol,
        delegatedAccountSyncService: DelegatedAccountSyncServiceProtocol,
        assetListModelObservable: AssetListModelObservable
    ) -> AssetListViewProtocol? {
        guard let currencyManager = CurrencyManager.shared,
              let walletConnect = dAppMediator.children.first(
                  where: { $0 is WalletConnectDelegateInputProtocol }
              ) as? WalletConnectDelegateInputProtocol else {
            return nil
        }

        let interactor = AssetListInteractor(
            selectedWalletSettings: SelectedWalletSettings.shared,
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            assetListModelObservable: assetListModelObservable,
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
            walletNotificationService: walletNotificationService,
            nftLocalSubscriptionFactory: NftLocalSubscriptionFactory.shared,
            pendingMultisigLocalSubscriptionFactory: MultisigOperationsLocalSubscriptionFactory.shared,
            externalBalancesSubscriptionFactory: ExternalBalanceLocalSubscriptionFactory.shared,
            priceLocalSubscriptionFactory: PriceProviderFactory.shared,
            assetVisibilitySubscriptionFactory: AssetVisibilityLocalSubscriptionFactory.shared,
            defaultAssetsProvider: DefaultAssetsProvider.shared,
            operationQueue: OperationManagerFacade.sharedDefaultQueue,
            eventCenter: EventCenter.shared,
            settingsManager: SettingsManager.shared,
            currencyManager: currencyManager,
            walletConnect: walletConnect,
            applicationHandler: ApplicationHandler(),
            priceRefreshProvider: PriceProviderFactory.shared,
            logger: Logger.shared
        )

        let wireframe = AssetListWireframe(
            assetListModelObservable: assetListModelObservable,
            dAppMediator: dAppMediator,
            walletNotificationService: walletNotificationService,
            delegatedAccountSyncService: delegatedAccountSyncService
        )

        let nftDownloadService = NftFileDownloadService(
            cacheBasePath: ApplicationConfig.shared.fileCachePath,
            fileRepository: FileRepository(),
            fileDownloadFactory: FileDownloadOperationFactory(),
            operationQueue: OperationManagerFacade.fileDownloadQueue
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: currencyManager)
        let viewModelFactory = AssetListViewModelFactory(
            priceAssetInfoFactory: priceAssetInfoFactory,
            assetFormatterFactory: AssetBalanceFormatterFactory(),
            chainAssetViewModelFactory: ChainAssetViewModelFactory(),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            percentFormatter: NumberFormatter.signedPercent.localizableResource(),
            quantityFormatter: NumberFormatter.quantity.localizableResource(),
            nftDownloadService: nftDownloadService,
            currencyManager: currencyManager
        )
        let localizationManager = LocalizationManager.shared
        let appearanceFacade = AppearanceFacade.shared

        let presenter = AssetListPresenter(
            interactor: interactor,
            wireframe: wireframe,
            viewModelFactory: viewModelFactory,
            inlinableAlertViewModelFactory: InlinableAlertViewModelFactory(),
            privacyStateManager: PrivacyStateManager.shared,
            localizationManager: localizationManager,
            appearanceFacade: appearanceFacade
        )

        guard let bannerModule = BannersViewFactory.createView(
            domain: .assets,
            output: presenter,
            inputOwner: presenter,
            locale: localizationManager.selectedLocale
        ) else { return nil }

        let view = AssetListViewController(
            presenter: presenter,
            bannersViewProvider: bannerModule,
            localizationManager: localizationManager
        )

        presenter.view = view
        interactor.presenter = presenter

        return view
    }
}
