import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SubtensorUnstakeSetupAnalyticsSource: AnyObject {
    var target: SubtensorStakeTarget? { get }
    var group: SubtensorPortfolioGroup? { get }
    var basis: SubtensorGroupUnstakeBasis? { get }
    var isRoot: Bool { get }
    var price: PriceData? { get }

    func holdRemainingBlocks(for amount: Balance?) -> UInt64?
}

extension SubtensorUnstakeSetupPresenter: SubtensorUnstakeSetupAnalyticsSource {}

extension SubtensorUnstakeSetupPresenter {
    var dataAnalytics: SubtensorDataAnalytics? { nil }
}

final class SubtensorUnstakeSetupAnalytics: AnalyticsTracking {
    private static let reportedValidations: Set<DataValidationId> = [
        .fee,
        .balance,
        .quoteAvailable,
        .slippageTolerance,
        .priceImpact,
        .positionsFresh,
        .rootUnlockInterval,
        .sellExceedsAvailable,
        .sellBelowMinimumOut,
        .sellRemainderSwept,
        .sellRemainderErased
    ]

    weak var source: SubtensorUnstakeSetupAnalyticsSource?

    private let chainAsset: ChainAsset
    private let walletType: AnalyticsWalletType
    private let outcomes = SubtensorValidationOutcomes()
    private let retry = SubtensorDataRetryPairing(screen: .unstakeSetup)
    private var isBlockedTracked = false

    init(chainAsset: ChainAsset, walletType: AnalyticsWalletType) {
        self.chainAsset = chainAsset
        self.walletType = walletType
    }
}

private extension SubtensorUnstakeSetupAnalytics {
    var validationContext: SubtensorValidationOutcomes.Context {
        SubtensorValidationOutcomes.Context(flow: .unstake, stage: .setup, target: source?.target?.analyticsTarget)
    }

    func trackBlocked(_ reason: StakingBlockedReason) {
        trackAnalytics(
            .subtensorStakingBlocked(
                flow: .unstake,
                reason: reason,
                walletType: walletType,
                target: source?.target?.analyticsTarget
            )
        )
    }

    func trackBlockedIfNeeded() {
        guard
            !isBlockedTracked,
            let source,
            let basis = source.basis,
            let group = source.group,
            !group.positions.isEmpty else {
            return
        }

        let reason: StakingBlockedReason

        if source.holdRemainingBlocks(for: nil) != nil {
            reason = .rootHold
        } else if basis.available == 0 {
            reason = .allLocked
        } else {
            return
        }

        isBlockedTracked = true

        trackBlocked(reason)
    }

    func trackInitiated(_ model: SubtensorConfirmModel) {
        guard
            case let .unstake(unstakeModel) = model.mode,
            let source,
            let group = source.group,
            let subject = chainAsset.subtensorAnalyticsSubject(for: model.target) else {
            return
        }

        let shape = UnstakeAnalyticsShape(
            mode: unstakeModel.plan.emptiesGroup(group) ? .full : .partial,
            hotkeys: group.positions.isEmpty ? nil : CountBucket(count: group.positions.count),
            hasLocked: model.hasLockedStake,
            slippage: model.tolerance?.analyticsSlippageBucket
        )

        let taoAmount = source.isRoot ? unstakeModel.amount : model.acknowledgedQuote?.expectedOut

        trackAnalytics(
            .subtensorUnstakeInitiated(
                subject: subject,
                shape: shape,
                amount: chainAsset.subtensorAmountBucket(taoAmount, price: source.price)
            )
        )
    }

    func isReported(_ event: DataValidationEvent) -> Bool {
        guard case let .stopped(id?, _) = event, SubtensorValidationOutcomes.kind(for: id) != nil else {
            return true
        }

        return Self.reportedValidations.contains(id)
    }
}

extension SubtensorUnstakeSetupAnalytics: SubtensorUnstakeSetupViewProtocolObserver {
    func observe(_ call: SubtensorUnstakeSetupViewProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did, case .didReceive = call else {
            return
        }

        trackBlockedIfNeeded()
    }
}

extension SubtensorUnstakeSetupAnalytics: SubtensorBaseInteractorOutputProtocolObserver {
    func observe(_ call: SubtensorBaseInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard case let .didReceiveBaseError(error) = call else {
            return
        }

        switch phase {
        case .will:
            retry.data.trackFailure(error)
            retry.beginFailureHandling(error.analyticsEndpoint)
        case .did:
            retry.endFailureHandling()
        }
    }
}

extension SubtensorUnstakeSetupAnalytics: SubtensorUnstakeSetupInteractorOutputProtocolObserver {
    func observe(_ call: SubtensorUnstakeSetupInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard case let .didReceiveSubnetsInfoError(error) = call else {
            return
        }

        switch phase {
        case .will:
            retry.data.trackFailure(error, endpoint: .chainRpc)
            retry.beginFailureHandling(.chainRpc)
        case .did:
            retry.endFailureHandling()
        }
    }
}

extension SubtensorUnstakeSetupAnalytics: SubtensorStakeSetupWireframeProtocolObserver {
    func observe(_ call: SubtensorStakeSetupWireframeProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .showConfirmation(_, model) = call else {
            return
        }

        trackInitiated(model)
    }
}

extension SubtensorUnstakeSetupAnalytics: SubtensorErrorPresentableObserver {
    func observe(_ call: SubtensorErrorPresentableCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .presentSubnetTradesUnavailable = call else {
            return
        }

        trackBlocked(.tradesUnavailable)
    }
}

extension SubtensorUnstakeSetupAnalytics: DataValidationObserving {
    func didObserveValidation(_ event: DataValidationEvent, runner: ObjectIdentifier) {
        guard isReported(event) else {
            return
        }

        outcomes.handle(event, runner: runner, context: validationContext)
    }
}

extension SubtensorUnstakeSetupAnalytics: RetryAlertObserving {
    func didPresentRetryAlert(_ alert: RetryAlertId) {
        retry.didPresentRetryAlert(alert)
    }

    func didTapRetry(_ alert: RetryAlertId) {
        retry.didTapRetry(alert)
    }
}
