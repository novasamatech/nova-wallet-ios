// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
import UIKit
@testable import novawallet

extension CaptureDescribe {
    static func hotkey(_ hotkey: AccountId?) -> String {
        guard let hotkey else {
            return "none"
        }

        if hotkey == HarnessFixture.validatorA {
            return "A"
        }

        if hotkey == HarnessFixture.validatorB {
            return "B"
        }

        return hotkey.toHex()
    }

    static func target(_ target: SubtensorStakeTarget) -> String {
        target.isRoot ? "root" : "subnet:\(target.netuid)"
    }
}

final class HarnessStartStakingWireframe: StartStakingDirectConfirmWireframeProtocol, ModalAlertPresenting,
    CaptureAlertPresenting {
    let alerts = CaptureAlerts()

    func presentExtrinsicSubmission(from _: ControllerBackedProtocol?, params: ExtrinsicSubmissionPresentingParams) {
        CaptureRecorder.nav(
            "presentExtrinsicSubmission completion=\(params.preferredCompletionAction) sender=\(params.sender != nil)"
        )
    }

    func showSelectedValidators(from _: StartStakingConfirmViewProtocol?, validators: PreparedValidators) {
        CaptureRecorder.nav("showSelectedValidators count=\(validators.targets.count)")
    }
}

final class HarnessConfirmWireframe: SubtensorConfirmWireframeProtocol, CaptureAlertPresenting {
    let alerts = CaptureAlerts()
    private(set) var operationResults = 0
    private(set) weak var resultDelegate: SubtensorOperationResultDelegate?

    var state: SubtensorSharedStateProtocol {
        fatalError("the harness wireframe has no shared state")
    }

    func showOperationResult(
        from _: ControllerBackedProtocol?,
        request: SubtensorOperationResultRequest,
        delegate: SubtensorOperationResultDelegate
    ) {
        operationResults += 1
        resultDelegate = delegate

        CaptureRecorder.nav(
            "showOperationResult origin=\(request.origin) target=\(CaptureDescribe.target(request.target)) " +
                "validator=\(CaptureDescribe.hotkey(request.validator.hotkey)) payAmount=\(request.payAmount) " +
                "slippage=\(CaptureDescribe.rational(request.slippage)) " +
                "quoteOut=\(CaptureDescribe.value(request.quote?.expectedOut)) " +
                "hotkeys=\(request.groupHotkeyCount) empties=\(request.emptiesPosition) " +
                "locked=\(request.hasLockedStake) taoPrice=\(CaptureDescribe.value(request.prices.taoPrice?.price)) " +
                "costBasis=\(request.costBasis != nil) shield=\(request.shieldQuote != nil)"
        )
    }
}

final class HarnessStakeSetupWireframe: SubtensorStakeSetupWireframeProtocol, CaptureAlertPresenting {
    let alerts = CaptureAlerts()
    private(set) var confirmations = 0
    private(set) var taoOptionsShown = 0
    private(set) var subnetListPushes = 0
    private(set) var validatorSelections = 0
    private(set) weak var subnetSelectDelegate: SubtensorSubnetSelectDelegate?
    private(set) weak var validatorSelectDelegate: SubtensorValidatorSelectDelegate?

    var state: SubtensorSharedStateProtocol {
        fatalError("the harness wireframe has no shared state")
    }

    func showTaoFunding(
        from _: SubtensorStakeSetupViewProtocol?,
        funding: SubtensorTaoFunding,
        account _: MetaChainAccountResponse
    ) {
        switch funding {
        case .swap:
            CaptureRecorder.nav("showTaoFunding swap")
        case .receive:
            CaptureRecorder.nav("showTaoFunding receive")
        }
    }

    func showGetTaoOptions(from _: SubtensorStakeSetupViewProtocol?, locale _: Locale) {
        taoOptionsShown += 1
        CaptureRecorder.nav("showGetTaoOptions")
    }

    func showAllSubnets(
        from _: SubtensorStakeSetupViewProtocol?,
        browseState: SubtensorSubnetBrowseState,
        delegate: SubtensorSubnetSelectDelegate,
        mode: SubtensorStakeSetupMode,
        rootEntryPresentation: SubtensorRootEntryPresentation
    ) {
        let source = SubtensorStakeSetupWireframe.subnetListSource(mode: mode, rootEntryPresentation: rootEntryPresentation)

        subnetListPushes += 1
        subnetSelectDelegate = delegate

        CaptureRecorder.nav(
            "showAllSubnets source=\(source.rawValue) sort=\(browseState.sort) " +
                "hideThinPools=\(browseState.filters.hideThinPools)"
        )
    }

    func showConfirmation(from _: ControllerBackedProtocol?, model: SubtensorConfirmModel) {
        confirmations += 1

        CaptureRecorder.nav(
            "showConfirmation origin=\(model.origin) target=\(CaptureDescribe.target(model.target)) " +
                "validator=\(CaptureDescribe.hotkey(model.validator.hotkey)) amount=\(model.amount) " +
                "tolerance=\(CaptureDescribe.rational(model.tolerance)) " +
                "acknowledgedSpot=\(CaptureDescribe.value(model.acknowledgedQuote?.quote.spotPrice)) " +
                "locked=\(model.hasLockedStake) shieldFallback=\(model.isShieldQuoteFallback)"
        )
    }

    func showValidatorSelection(
        from _: SubtensorStakeSetupViewProtocol?,
        target: SubtensorStakeTarget,
        selectedHotkey: AccountId?,
        recommendedHotkey: AccountId?,
        delegate: SubtensorValidatorSelectDelegate
    ) {
        let analytics = SubtensorStakeSetupWireframe.validatorSelectAnalytics(recommendedHotkey: recommendedHotkey)

        validatorSelections += 1
        validatorSelectDelegate = delegate

        CaptureRecorder.nav(
            "showValidatorSelection target=\(CaptureDescribe.target(target)) " +
                "selected=\(CaptureDescribe.hotkey(selectedHotkey)) " +
                "recommended=\(CaptureDescribe.hotkey(analytics.recommendedHotkey)) " +
                "abandonTracker=\(analytics.abandonTracker == nil ? "none" : "set")"
        )
    }

    func showSubnetDetails(
        from _: SubtensorStakeSetupViewProtocol?,
        input: SubtensorSubnetDetailsInput,
        delegate _: SubtensorSubnetSelectDelegate
    ) {
        CaptureRecorder.nav(
            "showSubnetDetails target=\(CaptureDescribe.target(input.target)) " +
                "validator=\(CaptureDescribe.hotkey(input.validator?.hotkey)) " +
                "recommended=\(CaptureDescribe.hotkey(input.recommendedHotkey))"
        )
    }

    func showRootDetails(from _: SubtensorStakeSetupViewProtocol?, browseState: SubtensorSubnetBrowseState) {
        CaptureRecorder.nav("showRootDetails sort=\(browseState.sort)")
    }

    func showSlippageSettings(
        from _: SubtensorStakeSetupViewProtocol?,
        current: BigRational,
        completion _: @escaping (BigRational) -> Void
    ) {
        CaptureRecorder.nav("showSlippageSettings current=\(CaptureDescribe.rational(current))")
    }

    func popTopControllers(from _: SubtensorStakeSetupViewProtocol?, completion _: @escaping () -> Void) {
        CaptureRecorder.nav("popTopControllers")
    }
}
