import Foundation
import Foundation_iOS
import NovaModuleSeam

enum SubtensorStakeSetupViewFactory {
    static func createRootDetailsView(
        for state: SubtensorSharedStateProtocol,
        browseState: SubtensorSubnetBrowseState = .init(),
        presentation: SubtensorRootEntryPresentation = .standard
    ) -> SubtensorStakeSetupViewProtocol? {
        createView(for: state, mode: .rootDetails, browseState: browseState, rootEntryPresentation: presentation)
    }

    static func createSubnetView(
        for state: SubtensorSharedStateProtocol,
        target: SubtensorStakeTarget,
        validator: SubtensorValidatorDirectoryItem?,
        recommendedHotkey: AccountId?,
        browseState: SubtensorSubnetBrowseState
    ) -> SubtensorStakeSetupViewProtocol? {
        guard !target.isRoot else {
            return nil
        }

        return createView(
            for: state,
            mode: .subnetPick(target: target, validator: validator),
            browseState: browseState,
            recommendedHotkey: recommendedHotkey
        )
    }

    static func createQuickPickView(
        for state: SubtensorSharedStateProtocol,
        order: SubtensorQuickPickOrder
    ) -> SubtensorStakeSetupViewProtocol? {
        guard order != .root else { return nil }
        return createView(
            for: state,
            mode: .quickPick(order),
            browseState: SubtensorSubnetBrowseState(order: order),
            quickPickVisit: SubtensorQuickPickVisit(order: order)
        )
    }

    static func createAddStakeView(
        for state: SubtensorSharedStateProtocol,
        position: SubtensorPosition
    ) -> SubtensorStakeSetupViewProtocol? {
        guard position.netuid == SubtensorPallet.rootNetuid else {
            return nil
        }

        return createView(for: state, mode: .addStake(position: position))
    }

    static func createBuyMoreView(
        for state: SubtensorSharedStateProtocol,
        position: SubtensorPosition
    ) -> SubtensorStakeSetupViewProtocol? {
        guard position.netuid != SubtensorPallet.rootNetuid else {
            return nil
        }

        return createView(for: state, mode: .buyMore(position: position))
    }
}

private extension SubtensorStakeSetupViewFactory {
    static func makeSwapStateFactory(
        for account: MetaChainAccountResponse,
        observable: AssetListModelObservable
    ) -> () -> SwapTokensFlowStateProtocol? {
        {
            guard let wallet = SelectedWalletSettings.shared.value, wallet.metaId == account.metaId else {
                return nil
            }

            return SwapTokensFlowState(
                assetListObservable: observable,
                assetExchangeParams: AssetExchangeGraphProvidingParams(wallet: wallet)
            )
        }
    }

    // swiftlint:disable:next function_body_length
    static func createView(
        for state: SubtensorSharedStateProtocol,
        mode: SubtensorStakeSetupMode,
        browseState: SubtensorSubnetBrowseState = .init(),
        quickPickVisit: SubtensorQuickPickVisit? = nil,
        rootEntryPresentation: SubtensorRootEntryPresentation = .standard,
        recommendedHotkey: AccountId? = nil
    ) -> SubtensorStakeSetupViewProtocol? {
        guard let services = SubtensorFlowServicesFactory.createServices(for: state) else {
            return nil
        }

        let chainAsset = state.stakingOption.chainAsset
        let interactor = SubtensorStakeSetupInteractor(
            flowServices: services,
            state: state,
            makeSwapState: makeSwapStateFactory(for: services.account, observable: state.flowState.assetListObservable),
            blockTimeOperationFactory: BlockTimeOperationFactory(chain: chainAsset.chain), logger: Logger.shared
        )

        let analytics = SubtensorStakeSetupAnalytics(
            chainAsset: chainAsset,
            walletType: services.account.chainAccount.type.analyticsWalletType,
            rootEntryPresentation: rootEntryPresentation
        )

        let scope = ModuleSeamScope(observer: analytics)

        let wireframe = SubtensorStakeSetupWireframeProtocolSeam(
            SubtensorStakeSetupWireframe(state: state),
            scope: scope,
            role: .member
        )

        let priceAssetInfoFactory = PriceAssetInfoFactory(currencyManager: services.currencyManager)
        let localizationManager = LocalizationManager.shared

        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            priceAssetInfoFactory: priceAssetInfoFactory
        )

        let dataValidationFactory = SubtensorValidationFactory(
            presentable: wireframe,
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
            wireframe: wireframe,
            mode: mode,
            chainAsset: chainAsset,
            selectedAccount: services.account,
            slippage: state.earnServices.earnSettings.slippageTolerance,
            dataValidationFactory: dataValidationFactory,
            balanceViewModelFactory: balanceViewModelFactory,
            viewModelFactory: viewModelFactory,
            localizationManager: localizationManager,
            logger: Logger.shared,
            browseState: browseState,
            quickPickVisit: quickPickVisit,
            rootEntryPresentation: rootEntryPresentation,
            recommendedHotkey: recommendedHotkey
        )

        let view = SubtensorStakeSetupViewController(
            presenter: SubtensorStakeSetupPresenterProtocolSeam(presenter, scope: scope, role: .anchor),
            localizationManager: localizationManager
        )

        let viewSeam = SubtensorStakeSetupViewProtocolSeam(view, scope: scope, role: .weakMember)
        let outputSeam = SubtensorStakeSetupInteractorOutputProtocolSeam(presenter, scope: scope, role: .member)

        presenter.view = viewSeam
        interactor.presenter = outputSeam
        dataValidationFactory.view = view
        analytics.source = presenter

        return view
    }
}
