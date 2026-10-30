import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SubtensorStakeSetupAnalyticsSource: AnyObject {
    var mode: SubtensorStakeSetupMode { get }
    var target: SubtensorStakeTarget? { get }
    var price: PriceData? { get }
    var presetError: Error? { get }
    var recommendedHotkey: AccountId? { get }
    var positionsState: Multistaking.SubtensorState? { get }
    var quickPickVisit: SubtensorQuickPickVisit? { get }
    var isValidatorPending: Bool { get }
    var stakeAmountState: SubtensorStakeSetupAmountState { get }
}

extension SubtensorStakeSetupPresenter: SubtensorStakeSetupAnalyticsSource {
    var isValidatorPending: Bool { validatorState == .pending }

    var stakeAmountState: SubtensorStakeSetupAmountState { createViewModelInput().amountState }
}

extension SubtensorStakeSetupPresenter {
    var dataAnalytics: SubtensorDataAnalytics? { nil }
}

final class SubtensorStakeSetupAnalytics: AnalyticsTracking {
    private static let reportedValidations: Set<DataValidationId> = [
        .fee,
        .balance,
        .feeReserve,
        .minStake,
        .quoteAvailable,
        .slippageTolerance,
        .priceImpact
    ]

    weak var source: SubtensorStakeSetupAnalyticsSource?

    private let chainAsset: ChainAsset
    private let walletType: AnalyticsWalletType
    private let rootEntryPresentation: SubtensorRootEntryPresentation
    private let funnel: FunnelTracker<SubtensorStakeFunnel>
    private let outcomes = SubtensorValidationOutcomes()
    private let retry = SubtensorDataRetryPairing(screen: .setup)
    private var isFunnelArmed = false
    private var isNoBalanceTracked = false
    private var isQuickPickTargetMissing = false
    private var wasValidatorPending = false

    init(
        chainAsset: ChainAsset,
        walletType: AnalyticsWalletType,
        rootEntryPresentation: SubtensorRootEntryPresentation
    ) {
        self.chainAsset = chainAsset
        self.walletType = walletType
        self.rootEntryPresentation = rootEntryPresentation

        funnel = FunnelTracker(subject: SubtensorStakeFunnelSubject(), stage: .setup, proceedsOn: .initiated)
    }
}

private extension SubtensorStakeSetupAnalytics {
    var validationContext: SubtensorValidationOutcomes.Context {
        SubtensorValidationOutcomes.Context(flow: .stake, stage: .setup, target: source?.target?.analyticsTarget)
    }

    func snapshotAbandon() {
        guard isFunnelArmed, let mode = source?.mode else {
            return
        }

        funnel.subject.tracksAbandon = mode.origin == .newPosition
        funnel.subject.abandonTarget = mode.initialTarget?.analyticsTarget
    }

    func trackScreenOpened() {
        isFunnelArmed = true

        guard rootEntryPresentation == .quickPickRoot else {
            return
        }

        trackTypeSelected(.root, method: .quickPickRoot)
    }

    func trackTypeSelected(_ target: SubtensorStakeTarget, method: StakingAnalyticsSelectionMethod) {
        let event = chainAsset.subtensorAnalyticsSubject(for: target).map { subject in
            AnalyticsEvent.subtensorTypeSelected(subject: subject, method: method, netuid: target.analyticsNetuid)
        }

        trackAnalytics(event)
    }

    func trackQuickPickSelectedIfResolved() {
        guard
            isQuickPickTargetMissing,
            let target = source?.target,
            let method = source?.quickPickVisit?.order.analyticsSelectionMethod else {
            return
        }

        trackTypeSelected(target, method: method)
    }

    func trackBlocked(_ reason: StakingBlockedReason) {
        trackAnalytics(
            .subtensorStakingBlocked(
                flow: .stake,
                reason: reason,
                walletType: walletType,
                target: source?.target?.analyticsTarget
            )
        )
    }

    func trackNoBalanceIfNeeded() {
        guard !isNoBalanceTracked, let source, !source.mode.isLocked, source.stakeAmountState == .noTao else {
            return
        }

        isNoBalanceTracked = true

        trackBlocked(.noBalance)
    }

    func trackPresetRetryIfNeeded() {
        guard source?.presetError != nil else {
            return
        }

        retry.data.trackRetry(.recommendations)
    }

    func trackPresetFailureIfNeeded(_ error: Error) {
        guard wasValidatorPending, let source, !source.isValidatorPending, source.presetError != nil else {
            return
        }

        retry.data.trackFailure(error, endpoint: .recommendations)
    }

    func trackSubnetFailureIfNeeded(_ error: Error) {
        guard case .buyMore = source?.mode else {
            return
        }

        retry.data.trackFailure(error, endpoint: .chainRpc)
        retry.beginFailureHandling(.chainRpc)
    }

    func trackInitiated(_ model: SubtensorConfirmModel) {
        funnel.subject.staking = chainAsset.subtensorAnalyticsSubject(for: model.target)
        funnel.subject.mode = model.origin.analyticsStakingMode
        funnel.subject.validatorSource = validatorSource(for: model)
        funnel.subject.slippage = model.tolerance?.analyticsSlippageBucket
        funnel.subject.amount = chainAsset.subtensorAmountBucket(model.amount, price: source?.price)

        funnel.record(.initiated)
    }

    func validatorSource(for model: SubtensorConfirmModel) -> StakingValidatorSource {
        let group = source?.positionsState.flatMap {
            SubtensorPortfolioBuilder.build(state: $0).group(netuid: model.target.netuid)
        }

        let positions = (group?.positions ?? []) + [source?.mode.lockedPosition].compactMap { $0 }

        if positions.contains(where: { $0.hotkey == model.validator.hotkey && $0.stakeAlpha > 0 }) {
            return .existingHotkey
        }

        return model.validator.hotkey == source?.recommendedHotkey ? .recommended : .manual
    }

    func isReported(_ event: DataValidationEvent) -> Bool {
        guard case let .stopped(id?, _) = event, SubtensorValidationOutcomes.kind(for: id) != nil else {
            return true
        }

        return Self.reportedValidations.contains(id)
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorStakeSetupPresenterProtocolObserver {
    func observe(_ call: SubtensorStakeSetupPresenterProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will else {
            snapshotAbandon()
            return
        }

        switch call {
        case .setup:
            trackScreenOpened()
        case .retry:
            trackPresetRetryIfNeeded()
        case .showAllSubnets, .didAppear, .updateAmount, .selectMax, .selectAmountPercentage, .selectValidator,
             .selectCardHeader, .selectSettings, .showSwapRateInfo, .showAvgBuyPriceInfo, .getTao, .proceed:
            break
        }
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorStakeSetupViewProtocolObserver {
    func observe(_ call: SubtensorStakeSetupViewProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did else {
            return
        }

        if case .didReceive = call {
            trackNoBalanceIfNeeded()
        }

        snapshotAbandon()
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorBaseInteractorOutputProtocolObserver {
    func observe(_ call: SubtensorBaseInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard case let .didReceiveBaseError(error) = call else {
            if phase == .did {
                snapshotAbandon()
            }

            return
        }

        switch phase {
        case .will:
            retry.data.trackFailure(error)
            retry.beginFailureHandling(error.analyticsEndpoint)
        case .did:
            retry.endFailureHandling()
            snapshotAbandon()
        }
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorStakeSetupInteractorOutputProtocolObserver {
    func observe(_ call: SubtensorStakeSetupInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        switch (call, phase) {
        case (.didReceiveQuickPickSnapshot, .will):
            isQuickPickTargetMissing = source?.target == nil
        case (.didReceiveQuickPickSnapshot, .did):
            trackQuickPickSelectedIfResolved()
            snapshotAbandon()
        case (.didFailValidator, .will):
            wasValidatorPending = source?.isValidatorPending ?? false
        case let (.didFailValidator(error, _), .did):
            trackPresetFailureIfNeeded(error)
            snapshotAbandon()
        case let (.didFailSubnet(error), .will):
            trackSubnetFailureIfNeeded(error)
        case (.didFailSubnet, .did):
            retry.endFailureHandling()
            snapshotAbandon()
        case (_, .did):
            snapshotAbandon()
        case (_, .will):
            break
        }
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorStakeSetupWireframeProtocolObserver {
    func observe(_ call: SubtensorStakeSetupWireframeProtocolCall, phase: ModuleSeamPhase) {
        switch (call, phase) {
        case let (.showConfirmation(_, model), .will):
            trackInitiated(model)
        case (_, .did):
            snapshotAbandon()
        case (_, .will):
            break
        }
    }
}

extension SubtensorStakeSetupAnalytics: SubtensorErrorPresentableObserver {
    func observe(_ call: SubtensorErrorPresentableCall, phase: ModuleSeamPhase) {
        switch (call, phase) {
        case (.presentSubnetTradesUnavailable, .will):
            trackBlocked(.tradesUnavailable)
        case (_, .did):
            snapshotAbandon()
        case (_, .will):
            break
        }
    }
}

extension SubtensorStakeSetupAnalytics: DataValidationObserving {
    func didObserveValidation(_ event: DataValidationEvent, runner: ObjectIdentifier) {
        guard isReported(event) else {
            return
        }

        outcomes.handle(event, runner: runner, context: validationContext)
    }
}

extension SubtensorStakeSetupAnalytics: RetryAlertObserving {
    func didPresentRetryAlert(_ alert: RetryAlertId) {
        retry.didPresentRetryAlert(alert)
    }

    func didTapRetry(_ alert: RetryAlertId) {
        retry.didTapRetry(alert)
    }
}

private extension SubtensorQuickPickOrder {
    var analyticsSelectionMethod: StakingAnalyticsSelectionMethod? {
        switch self {
        case .poolSize: .quickPickPoolSize
        case .age: .quickPickAge
        case .apy: .quickPickApy
        case .root: nil
        }
    }
}
