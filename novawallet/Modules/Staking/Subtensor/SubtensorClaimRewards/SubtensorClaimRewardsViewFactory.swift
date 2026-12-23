import Foundation
import Foundation_iOS
import NovaModuleSeam

enum SubtensorClaimRewardsViewFactory {
    static func createView(
        for state: SubtensorSharedStateProtocol,
        model: SubtensorClaimRewardsModel
    ) -> SubtensorClaimRewardsViewProtocol? {
        let chainAsset = state.stakingOption.chainAsset

        guard
            let services = SubtensorFlowServicesFactory.createServices(for: state, observesBlocks: false),
            services.isFlowAccount(model.account) else {
            return nil
        }

        let interactor = SubtensorClaimRewardsInteractor(flowServices: services, state: state, logger: Logger.shared)

        let analytics = SubtensorClaimRewardsAnalytics(model: model, chainAsset: chainAsset)

        let scope = ModuleSeamScope(observer: analytics)

        let wireframe = SubtensorConfirmWireframeProtocolSeam(
            SubtensorConfirmWireframe(state: state),
            scope: scope,
            role: .member
        )

        let localizationManager = LocalizationManager.shared

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: services.currencyManager)

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframe,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let presenter = SubtensorClaimRewardsPresenter(
            interactor: interactor,
            wireframe: wireframe,
            chainAsset: chainAsset,
            model: model,
            viewModelFactory: SubtensorClaimRewardsViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            dataValidationFactory: dataValidationFactory,
            localizationManager: localizationManager,
            logger: Logger.shared
        )

        let view = SubtensorClaimRewardsViewController(
            presenter: SubtensorClaimRewardsPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            localizationManager: localizationManager
        )

        let outputSeam = SubtensorClaimRewardsInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = view
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return view
    }
}
