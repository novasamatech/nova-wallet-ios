// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
import Foundation
import Foundation_iOS
import NovaModuleSeam
@testable import novawallet

typealias StartStakingHarness = CaptureModule<
    StartStakingConfirmPresenterProtocol,
    StartStakingConfirmInteractorOutputProtocol,
    HarnessStartStakingView,
    HarnessStartStakingInteractor,
    HarnessStartStakingWireframe
>

typealias ConfirmHarness = CaptureModule<
    SubtensorConfirmPresenterProtocol,
    SubtensorBaseInteractorOutputProtocol,
    HarnessConfirmView,
    HarnessSubtensorInteractor,
    HarnessConfirmWireframe
>

typealias StakeSetupHarness = CaptureModule<
    SubtensorStakeSetupPresenterProtocol,
    SubtensorStakeSetupInteractorOutputProtocol,
    HarnessStakeSetupView,
    HarnessSubtensorInteractor,
    HarnessStakeSetupWireframe
>

typealias UnstakeSetupHarness = CaptureModule<
    SubtensorUnstakeSetupPresenterProtocol,
    SubtensorUnstakeSetupInteractorOutputProtocol,
    HarnessUnstakeSetupView,
    HarnessSubtensorInteractor,
    HarnessStakeSetupWireframe
>

typealias ClaimRewardsHarness = CaptureModule<
    SubtensorClaimRewardsPresenterProtocol,
    SubtensorClaimRewardsInteractorOutputProtocol,
    HarnessClaimRewardsView,
    HarnessSubtensorInteractor,
    HarnessConfirmWireframe
>

extension AnalyticsSeamsHarnessTests {
    func makeStartStaking(direct: Bool) -> StartStakingHarness {
        let chainAsset = HarnessFixture.chainAsset
        let interactor = HarnessStartStakingInteractor()
        let wireframe = HarnessStartStakingWireframe()

        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())
        )

        let dataValidatingFactory = StakingDataValidatingFactory(
            presentable: wireframe,
            balanceFactory: balanceViewModelFactory
        )

        let stakingOption: SelectedStakingOption = direct
            ? .direct(HarnessFixture.preparedValidators)
            : .pool(HarnessFixture.selectedPool)

        let analytics = StartStakingConfirmAnalytics(
            stakingOption: stakingOption,
            chainAsset: chainAsset,
            amount: 2
        )

        let scope = ModuleSeamScope(observer: analytics)

        let presenter: StartStakingConfirmPresenter

        if direct {
            presenter = StartStakingDirectConfirmPresenter(
                model: HarnessFixture.preparedValidators,
                interactor: StartStakingConfirmInteractorInputProtocolSeam(interactor, scope: scope, role: .member),
                wireframe: wireframe,
                amount: 2,
                chainAsset: chainAsset,
                selectedAccount: HarnessFixture.account(),
                balanceViewModelFactory: balanceViewModelFactory,
                dataValidatingFactory: dataValidatingFactory,
                quantityFormatter: NumberFormatter.quantity.localizableResource(),
                localizationManager: LocalizationManager.shared,
                logger: Logger.shared
            )
        } else {
            presenter = StartStakingPoolConfirmPresenter(
                model: HarnessFixture.selectedPool,
                interactor: StartStakingConfirmInteractorInputProtocolSeam(interactor, scope: scope, role: .member),
                wireframe: wireframe,
                amount: 2,
                chainAsset: chainAsset,
                selectedAccount: HarnessFixture.account(),
                balanceViewModelFactory: balanceViewModelFactory,
                dataValidatingFactory: dataValidatingFactory,
                localizationManager: LocalizationManager.shared,
                logger: Logger.shared
            )
        }

        let view = HarnessStartStakingView()
        let presenterSeam = StartStakingConfirmPresenterProtocolSeam(presenter, scope: scope, role: .anchor)
        let outputSeam = StartStakingConfirmInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = view
        interactor.presenter = outputSeam
        dataValidatingFactory.view = view

        return StartStakingHarness(
            view: view,
            presenterEntry: presenterSeam,
            output: outputSeam,
            interactor: interactor,
            wireframe: wireframe,
            presenter: presenter,
            companion: analytics
        )
    }

    func makeConfirm(_ model: SubtensorConfirmModel) -> ConfirmHarness {
        let chainAsset = HarnessFixture.chainAsset
        let interactor = HarnessSubtensorInteractor()
        let wireframe = HarnessConfirmWireframe()
        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())

        let analytics = SubtensorConfirmAnalytics(model: model, chainAsset: chainAsset)

        let scope = ModuleSeamScope(observer: analytics)

        let wireframeSeam = SubtensorConfirmWireframeProtocolSeam(wireframe, scope: scope, role: .member)

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframeSeam,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let presenter = SubtensorConfirmPresenter(
            interactor: interactor,
            wireframe: wireframeSeam,
            chainAsset: chainAsset,
            model: model,
            viewModelFactory: SubtensorConfirmViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            dataValidationFactory: dataValidationFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = HarnessConfirmView()
        let presenterSeam = SubtensorConfirmPresenterProtocolSeam(presenter, scope: scope, role: .anchor)
        let viewSeam = SubtensorConfirmViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorBaseInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return ConfirmHarness(
            view: view,
            presenterEntry: presenterSeam,
            output: outputSeam,
            interactor: interactor,
            wireframe: wireframe,
            presenter: presenter,
            companion: analytics
        )
    }
}
