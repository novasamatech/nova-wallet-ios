import Foundation
import Foundation_iOS
import NovaModuleSeam
import Operation_iOS

enum SubtensorConfirmViewFactory {
    static func createView(
        for state: SubtensorSharedStateProtocol,
        model: SubtensorConfirmModel
    ) -> SubtensorConfirmViewProtocol? {
        let chainAsset = state.stakingOption.chainAsset

        guard
            let services = SubtensorFlowServicesFactory.createServices(for: state),
            services.isFlowAccount(model.account) else {
            return nil
        }

        let interactor = SubtensorBaseInteractor(flowServices: services, state: state, logger: Logger.shared)

        let analytics = SubtensorConfirmAnalytics(model: model, chainAsset: chainAsset)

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
        dataValidationFactory.feeTokenAsset = model.direction == .buy ? nil : chainAsset

        let presenter = SubtensorConfirmPresenter(
            interactor: interactor,
            wireframe: wireframe,
            chainAsset: chainAsset,
            model: model,
            viewModelFactory: SubtensorConfirmViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            dataValidationFactory: dataValidationFactory,
            localizationManager: localizationManager,
            logger: Logger.shared
        )

        let view = SubtensorConfirmViewController(
            presenter: SubtensorConfirmPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            mode: createViewMode(for: model),
            localizationManager: localizationManager
        )

        let viewSeam = SubtensorConfirmViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorBaseInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.basePresenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return view
    }

    private static func createViewMode(for model: SubtensorConfirmModel) -> SubtensorConfirmViewLayout.Mode {
        guard model.target.isRoot else {
            return .swap(model.direction)
        }

        return model.direction == .buy ? .rootStake : .rootUnstake
    }
}
