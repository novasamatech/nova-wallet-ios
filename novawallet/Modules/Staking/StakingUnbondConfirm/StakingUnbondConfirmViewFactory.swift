import Foundation
import Foundation_iOS
import Keystore_iOS
import Operation_iOS
import NovaAnalytics

struct StakingUnbondConfirmViewFactory {
    static func createView(
        from amount: Decimal,
        state: RelaychainStakingSharedStateProtocol
    ) -> StakingUnbondConfirmViewProtocol? {
        guard let interactor = createInteractor(state: state),
              let currencyManager = CurrencyManager.shared else {
            return nil
        }

        return createView(
            with: interactor,
            wireframe: StakingUnbondConfirmWireframe(),
            amount: amount,
            stakingType: state.stakingOption.type.analyticsType,
            priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: currencyManager)
        )
    }

    private static func createView(
        with interactor: StakingUnbondConfirmInteractor,
        wireframe: StakingUnbondConfirmWireframeProtocol,
        amount: Decimal,
        stakingType: StakingAnalyticsType,
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    ) -> StakingUnbondConfirmViewProtocol {
        let chainAsset = interactor.chainAsset
        let assetInfo = chainAsset.assetDisplayInfo
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let confirmationViewModelFactory = StakingUnbondConfirmViewModelFactory()

        let dataValidatingFactory = StakingDataValidatingFactory(presentable: wireframe)
        dataValidatingFactory.feeTokenAsset = chainAsset
        dataValidatingFactory.currentFeeOrigin = { [weak interactor] in interactor?.controllerFee.fundingOrigin }

        let presenter = StakingUnbondConfirmPresenter(
            interactor: interactor,
            wireframe: wireframe,
            inputAmount: amount,
            confirmViewModelFactory: confirmationViewModelFactory,
            balanceViewModelFactory: balanceViewModelFactory,
            dataValidatingFactory: dataValidatingFactory,
            assetInfo: assetInfo,
            chain: chainAsset.chain,
            stakingType: stakingType,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = StakingUnbondConfirmViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared
        )

        presenter.view = view
        interactor.presenter = presenter
        dataValidatingFactory.view = view

        return view
    }

    private static func createInteractor(
        state: RelaychainStakingSharedStateProtocol
    ) -> StakingUnbondConfirmInteractor? {
        let chainAsset = state.stakingOption.chainAsset

        guard
            let metaAccount = SelectedWalletSettings.shared.value,
            let selectedAccount = metaAccount.fetch(for: chainAsset.chain.accountRequest()),
            let currencyManager = CurrencyManager.shared else {
            return nil
        }

        let chainRegistry = ChainRegistryFacade.sharedRegistry
        let operationQueue = OperationManagerFacade.sharedDefaultQueue

        guard
            let connection = chainRegistry.getConnection(for: chainAsset.chain.chainId),
            let runtimeService = chainRegistry.getRuntimeProvider(
                for: chainAsset.chain.chainId
            ) else {
            return nil
        }

        let stakingDurationFactory = state.createStakingDurationOperationFactory(
            for: OperationManagerFacade.sharedDefaultQueue
        )

        let extrinsicServiceFactory = ExtrinsicServiceFactory(
            runtimeRegistry: runtimeService,
            engine: connection,
            operationQueue: operationQueue,
            userStorageFacade: UserDataStorageFacade.shared,
            substrateStorageFacade: SubstrateDataStorageFacade.shared
        )

        let accountRepositoryFactory = AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)

        return StakingUnbondConfirmInteractor(
            selectedAccount: selectedAccount,
            chainAsset: chainAsset,
            chainRegistry: chainRegistry,
            stakingLocalSubscriptionFactory: state.localSubscriptionFactory,
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
            priceLocalSubscriptionFactory: PriceProviderFactory.shared,
            stakingDurationOperationFactory: stakingDurationFactory,
            unstakingDurationFactory: UnstakingDurationOperationFactory(
                chainRegistry: chainRegistry,
                operationQueue: OperationManagerFacade.sharedDefaultQueue
            ),
            extrinsicServiceFactory: extrinsicServiceFactory,
            signingWrapperFactory: SigningWrapperFactory(),
            accountRepositoryFactory: accountRepositoryFactory,
            feeProxy: ExtrinsicFeeProxy(),
            operationQueue: operationQueue,
            currencyManager: currencyManager
        )
    }
}
