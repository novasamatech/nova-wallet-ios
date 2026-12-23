import Foundation
import Foundation_iOS
import NovaModuleSeam

enum SubtensorUnstakeSetupViewFactory {
    static func createView(
        for state: SubtensorSharedStateProtocol,
        netuid: UInt16
    ) -> SubtensorUnstakeSetupViewProtocol? {
        guard let services = SubtensorFlowServicesFactory.createServices(for: state) else {
            return nil
        }

        let chainAsset = state.stakingOption.chainAsset
        let interactor = SubtensorUnstakeSetupInteractor(flowServices: services, state: state, logger: Logger.shared)

        let analytics = SubtensorUnstakeSetupAnalytics(
            chainAsset: chainAsset,
            walletType: services.account.chainAccount.type.analyticsWalletType
        )

        let scope = ModuleSeamScope(observer: analytics)

        let wireframe = SubtensorStakeSetupWireframeProtocolSeam(
            SubtensorStakeSetupWireframe(state: state),
            scope: scope,
            role: .member
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: services.currencyManager)
        let localizationManager = LocalizationManager.shared

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframe,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )
        dataValidationFactory.feeTokenAsset = chainAsset

        let presenter = SubtensorUnstakeSetupPresenter(
            interactor: interactor,
            wireframe: wireframe,
            netuid: netuid,
            chainAsset: chainAsset,
            selectedAccount: services.account,
            slippage: state.earnServices.earnSettings.slippageTolerance,
            dataValidationFactory: dataValidationFactory,
            viewModelFactory: createViewModelFactory(for: chainAsset, priceAssetInfoFactory: priceAssetInfoFactory),
            localizationManager: localizationManager,
            logger: Logger.shared
        )

        let view = SubtensorUnstakeSetupViewController(
            presenter: SubtensorUnstakeSetupPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            isRoot: netuid == SubtensorPallet.rootNetuid,
            localizationManager: localizationManager
        )

        let viewSeam = SubtensorUnstakeSetupViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorUnstakeSetupInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return view
    }
}

private extension SubtensorUnstakeSetupViewFactory {
    static func createViewModelFactory(
        for chainAsset: ChainAsset,
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    ) -> SubtensorUnstakeSetupViewModelFactory {
        SubtensorUnstakeSetupViewModelFactory(
            chainAsset: chainAsset,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: chainAsset.assetDisplayInfo,
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            quoteViewModelFactory: SubtensorQuoteViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            )
        )
    }
}
