import Foundation
import UIKit
import NovaAnalytics

final class SubtensorStakeSetupWireframe: SubtensorStakeSetupWireframeProtocol, GetTokenOptionsPresentable {
    let state: SubtensorSharedStateProtocol

    var assetListObservable: AssetListModelObservable { state.flowState.assetListObservable }

    init(state: SubtensorSharedStateProtocol) {
        self.state = state
    }

    func showAllSubnets(
        from view: SubtensorStakeSetupViewProtocol?,
        browseState: SubtensorSubnetBrowseState,
        delegate: SubtensorSubnetSelectDelegate,
        mode: SubtensorStakeSetupMode,
        rootEntryPresentation: SubtensorRootEntryPresentation
    ) {
        let source = Self.subnetListSource(mode: mode, rootEntryPresentation: rootEntryPresentation)

        guard let picker = SubtensorSubnetSelectViewFactory.createPicker(
            for: state, delegate: delegate, browseState: browseState, source: source
        ) else { return }
        view?.controller.presentWithCardLayout(picker, animated: true)
    }

    func showTaoFunding(
        from view: SubtensorStakeSetupViewProtocol?,
        funding: SubtensorTaoFunding,
        account: MetaChainAccountResponse
    ) {
        let chainAsset = state.stakingOption.chainAsset

        switch funding {
        case let .swap(swapState):
            pushSwapFlow(
                from: view,
                state: swapState,
                initState: SwapSetupInitState(payChainAsset: nil, receiveChainAsset: chainAsset),
                source: .getToken
            )
        case .receive:
            showGetTokensByReceive(from: view, chainAsset: chainAsset, metaChainAccountResponse: account)
        }
    }

    func showGetTaoOptions(from view: SubtensorStakeSetupViewProtocol?, locale: Locale) {
        guard let view else { return }

        FeeTokenRouter.shared.showGetToken(from: view, chainAsset: state.stakingOption.chainAsset, locale: locale)
    }

    func showConfirmation(
        from view: ControllerBackedProtocol?,
        model: SubtensorConfirmModel
    ) {
        guard let confirmView = SubtensorConfirmViewFactory.createView(
            for: state,
            model: model
        ) else {
            return
        }

        view?.controller.navigationController?.pushViewController(confirmView.controller, animated: true)
    }

    func showValidatorSelection(
        from view: SubtensorStakeSetupViewProtocol?,
        target: SubtensorStakeTarget,
        selectedHotkey: AccountId?,
        recommendedHotkey: AccountId?,
        delegate: SubtensorValidatorSelectDelegate
    ) {
        guard let selectView = SubtensorValidatorSelectViewFactory.createView(
            for: state,
            target: target,
            selectedHotkey: selectedHotkey,
            analytics: Self.validatorSelectAnalytics(recommendedHotkey: recommendedHotkey),
            delegate: delegate
        ) else {
            return
        }

        view?.controller.navigationController?.pushViewController(selectView.controller, animated: true)
    }

    func showSubnetDetails(
        from view: SubtensorStakeSetupViewProtocol?,
        input: SubtensorSubnetDetailsInput,
        delegate: SubtensorSubnetSelectDelegate
    ) {
        guard let detailsView = SubtensorSubnetDetailsViewFactory.createView(
            for: state,
            input: input,
            host: .pushed,
            abandonTracker: nil,
            delegate: delegate
        ) else {
            return
        }

        view?.controller.navigationController?.pushViewController(detailsView.controller, animated: true)
    }

    func showRootDetails(
        from view: SubtensorStakeSetupViewProtocol?,
        browseState: SubtensorSubnetBrowseState
    ) {
        guard let detailsView = SubtensorStakeSetupViewFactory.createRootDetailsView(
            for: state,
            browseState: browseState
        ) else {
            return
        }

        view?.controller.navigationController?.pushViewController(detailsView.controller, animated: true)
    }

    func showSlippageSettings(
        from view: SubtensorStakeSetupViewProtocol?,
        current: BigRational,
        completion: @escaping (BigRational) -> Void
    ) {
        guard let settingsView = SwapSlippageViewFactory.createSubtensorSheet(
            percent: current,
            chainAsset: state.stakingOption.chainAsset,
            completionHandler: completion
        ) else {
            return
        }

        view?.controller.present(settingsView.controller, animated: true)
    }
}

extension SubtensorStakeSetupWireframe {
    static func subnetListSource(
        mode: SubtensorStakeSetupMode,
        rootEntryPresentation: SubtensorRootEntryPresentation
    ) -> SubnetListSource {
        if case .rootDetails = mode, rootEntryPresentation == .standard {
            return .seeAllSubnets
        }

        return .setupCard
    }

    static func validatorSelectAnalytics(recommendedHotkey: AccountId?) -> SubtensorValidatorSelectAnalytics {
        SubtensorValidatorSelectAnalytics(recommendedHotkey: recommendedHotkey, abandonTracker: nil)
    }
}
