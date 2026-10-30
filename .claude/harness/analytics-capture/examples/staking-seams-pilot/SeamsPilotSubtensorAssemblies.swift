// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
import Foundation
import Foundation_iOS
import NovaModuleSeam
@testable import novawallet

extension AnalyticsSeamsHarnessTests {
    func makeStakeSetup(
        mode: SubtensorStakeSetupMode,
        quickPick: SubtensorQuickPickOrder? = nil,
        presentation: SubtensorRootEntryPresentation = .standard,
        recommendedHotkey: AccountId? = nil,
        slippage: BigRational = HarnessFixture.tolerance
    ) -> StakeSetupHarness {
        let chainAsset = HarnessFixture.chainAsset
        let account = HarnessFixture.account()
        let interactor = HarnessSubtensorInteractor()
        let wireframe = HarnessStakeSetupWireframe()
        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())

        let analytics = SubtensorStakeSetupAnalytics(
            chainAsset: chainAsset,
            walletType: account.chainAccount.type.analyticsWalletType,
            rootEntryPresentation: presentation
        )

        let scope = ModuleSeamScope(observer: analytics)

        let wireframeSeam = SubtensorStakeSetupWireframeProtocolSeam(wireframe, scope: scope, role: .member)

        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframeSeam,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let viewModelFactory = SubtensorStakeSetupViewModelFactory(
            chainAsset: chainAsset,
            balanceViewModelFactory: balanceViewModelFactory,
            quoteViewModelFactory: SubtensorQuoteViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            )
        )

        let presenter = SubtensorStakeSetupPresenter(
            interactor: interactor,
            wireframe: wireframeSeam,
            mode: mode,
            chainAsset: chainAsset,
            selectedAccount: account,
            slippage: slippage,
            dataValidationFactory: dataValidationFactory,
            balanceViewModelFactory: balanceViewModelFactory,
            viewModelFactory: viewModelFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared,
            browseState: SubtensorSubnetBrowseState(order: quickPick),
            quickPickVisit: quickPick.map { SubtensorQuickPickVisit(order: $0) },
            rootEntryPresentation: presentation,
            recommendedHotkey: recommendedHotkey
        )

        let view = HarnessStakeSetupView()
        let presenterSeam = SubtensorStakeSetupPresenterProtocolSeam(presenter, scope: scope, role: .anchor)
        let viewSeam = SubtensorStakeSetupViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorStakeSetupInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return StakeSetupHarness(
            view: view,
            presenterEntry: presenterSeam,
            output: outputSeam,
            interactor: interactor,
            wireframe: wireframe,
            presenter: presenter,
            companion: analytics
        )
    }

    func makeSubnetStakeSetup(slippage: BigRational = HarnessFixture.tolerance) -> StakeSetupHarness {
        makeStakeSetup(
            mode: .subnetPick(
                target: HarnessFixture.subnetTarget,
                validator: HarnessFixture.validatorItem(HarnessFixture.validatorA, netuid: HarnessFixture.netuid)
            ),
            recommendedHotkey: HarnessFixture.validatorA,
            slippage: slippage
        )
    }

    func makeUnstakeSetup(netuid: UInt16, slippage: BigRational = HarnessFixture.tolerance) -> UnstakeSetupHarness {
        let chainAsset = HarnessFixture.chainAsset
        let account = HarnessFixture.account()
        let interactor = HarnessSubtensorInteractor()
        let wireframe = HarnessStakeSetupWireframe()
        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())

        let analytics = SubtensorUnstakeSetupAnalytics(
            chainAsset: chainAsset,
            walletType: account.chainAccount.type.analyticsWalletType
        )

        let scope = ModuleSeamScope(observer: analytics)

        let wireframeSeam = SubtensorStakeSetupWireframeProtocolSeam(wireframe, scope: scope, role: .member)

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframeSeam,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let viewModelFactory = SubtensorUnstakeSetupViewModelFactory(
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

        let presenter = SubtensorUnstakeSetupPresenter(
            interactor: interactor,
            wireframe: wireframeSeam,
            netuid: netuid,
            chainAsset: chainAsset,
            selectedAccount: account,
            slippage: slippage,
            dataValidationFactory: dataValidationFactory,
            viewModelFactory: viewModelFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = HarnessUnstakeSetupView()
        let presenterSeam = SubtensorUnstakeSetupPresenterProtocolSeam(presenter, scope: scope, role: .anchor)
        let viewSeam = SubtensorUnstakeSetupViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorUnstakeSetupInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return UnstakeSetupHarness(
            view: view,
            presenterEntry: presenterSeam,
            output: outputSeam,
            interactor: interactor,
            wireframe: wireframe,
            presenter: presenter,
            companion: analytics
        )
    }

    func makeClaimRewards(accountType: MetaAccountModelType = .secrets) -> ClaimRewardsHarness {
        let chainAsset = HarnessFixture.chainAsset
        let interactor = HarnessSubtensorInteractor()
        let wireframe = HarnessConfirmWireframe()
        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())
        let model = HarnessFixture.claimModel(accountType: accountType)

        let analytics = SubtensorClaimRewardsAnalytics(model: model, chainAsset: chainAsset)

        let scope = ModuleSeamScope(observer: analytics)

        let wireframeSeam = SubtensorConfirmWireframeProtocolSeam(wireframe, scope: scope, role: .member)

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframeSeam,
            assetDisplayInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let presenter = SubtensorClaimRewardsPresenter(
            interactor: interactor,
            wireframe: wireframeSeam,
            chainAsset: chainAsset,
            model: model,
            viewModelFactory: SubtensorClaimRewardsViewModelFactory(
                chainAsset: chainAsset,
                priceAssetInfoFactory: priceAssetInfoFactory
            ),
            dataValidationFactory: dataValidationFactory,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        let view = HarnessClaimRewardsView()
        let presenterSeam = SubtensorClaimRewardsPresenterProtocolSeam(presenter, scope: scope, role: .anchor)
        let outputSeam = SubtensorClaimRewardsInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = view
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return ClaimRewardsHarness(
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
