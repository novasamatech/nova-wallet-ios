import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SubtensorClaimRewardsAnalyticsSource: AnyObject {
    var claimable: [SubtensorRootClaimPreview]? { get }
    var isPositionsSyncFailed: Bool { get }
    var isNothingToClaim: Bool { get }
    var shownPreview: SubtensorRootClaimPreview { get }
    var hotkey: AccountId { get }
    var price: PriceData? { get }
}

extension SubtensorClaimRewardsPresenter: SubtensorClaimRewardsAnalyticsSource {}

final class SubtensorClaimRewardsAnalytics: AnalyticsTracking {
    private static let reportedValidations: Set<DataValidationId> = [
        .positionsFresh,
        .fee,
        .balance
    ]

    weak var source: SubtensorClaimRewardsAnalyticsSource?

    private let model: SubtensorClaimRewardsModel
    private let chainAsset: ChainAsset
    private let outcomes = SubtensorValidationOutcomes()
    private let retry = SubtensorDataRetryPairing(screen: .claim)
    private var isPriceResolved = false
    private var isInitiatedTracked = false

    init(model: SubtensorClaimRewardsModel, chainAsset: ChainAsset) {
        self.model = model
        self.chainAsset = chainAsset
    }
}

private extension SubtensorClaimRewardsAnalytics {
    var isWatchOnly: Bool {
        model.account.chainAccount.type == .watchOnly
    }

    var validationContext: SubtensorValidationOutcomes.Context {
        SubtensorValidationOutcomes.Context(flow: .claim, stage: .confirm, target: .root)
    }

    func trackBlocked(_ reason: StakingBlockedReason) {
        trackAnalytics(
            .subtensorStakingBlocked(
                flow: .claim,
                reason: reason,
                walletType: model.account.chainAccount.type.analyticsWalletType,
                target: .root
            )
        )
    }

    func trackInitiatedIfReady() {
        guard
            !isInitiatedTracked,
            isPriceResolved,
            let source,
            source.claimable != nil || source.isPositionsSyncFailed,
            !isWatchOnly,
            !source.isNothingToClaim,
            let network = chainAsset.chain.analyticsNetworkName else {
            return
        }

        isInitiatedTracked = true

        let otherClaimable = source.claimable.map {
            SubtensorRootClaimRule.otherClaimableCount(in: $0, target: source.hotkey)
        } ?? 0

        trackAnalytics(
            .rewardsClaimInitiated(
                network: network,
                amount: chainAsset.subtensorAmountBucket(source.shownPreview.redeemable, price: source.price),
                validators: CountBucket(count: otherClaimable + 1)
            )
        )
    }
}

extension SubtensorClaimRewardsAnalytics: StakingGenericRewardsPresenterProtocolObserver {
    func observe(_ call: StakingGenericRewardsPresenterProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .setup = call, isWatchOnly else {
            return
        }

        trackBlocked(.watchOnly)
    }
}

extension SubtensorClaimRewardsAnalytics: SubtensorBaseInteractorOutputProtocolObserver {
    func observe(_ call: SubtensorBaseInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        switch (call, phase) {
        case (.didReceivePrice, .did):
            isPriceResolved = true
            trackInitiatedIfReady()
        case (.didReceivePositions, .did), (.didReceivePositionsSyncFailed, .did):
            trackInitiatedIfReady()
        case let (.didReceiveBaseError(error), .will):
            retry.data.trackFailure(error)
            retry.beginFailureHandling(error.analyticsEndpoint)
        case (.didReceiveBaseError, .did):
            retry.endFailureHandling()
        case (.didReceivePrice, .will), (.didReceivePositions, .will), (.didReceivePositionsSyncFailed, .will),
             (.didReceiveAssetBalance, _), (.didReceiveFee, _), (.didReceiveShieldQuote, _),
             (.didReceiveShieldQuoteFallback, _), (.didReceiveBlockNumber, _), (.didReceivePreflight, _),
             (.didReceiveQuote, _), (.didReceiveExistentialDeposit, _), (.didReceiveCatalogue, _),
             (.didReceiveSubnetLogos, _), (.didReceiveNovaFeeRate, _), (.didReceiveCostBasis, _),
             (.didReceiveRootHolds, _):
            break
        }
    }
}

extension SubtensorClaimRewardsAnalytics: SubtensorClaimErrorPresentableObserver {
    func observe(_ call: SubtensorClaimErrorPresentableCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .presentNothingToClaim = call else {
            return
        }

        trackBlocked(.claimBelowMinimum)
    }
}

extension SubtensorClaimRewardsAnalytics: DataValidationObserving {
    func didObserveValidation(_ event: DataValidationEvent, runner: ObjectIdentifier) {
        if case .stopped(.claimNotPending, .error) = event {
            trackBlocked(.claimPending)
        }

        guard SubtensorValidationOutcomes.isReported(event, allowlist: Self.reportedValidations) else {
            return
        }

        outcomes.handle(event, runner: runner, context: validationContext)
    }
}

extension SubtensorClaimRewardsAnalytics: RetryAlertObserving {
    func didPresentRetryAlert(_ alert: RetryAlertId) {
        retry.didPresentRetryAlert(alert)
    }

    func didTapRetry(_ alert: RetryAlertId) {
        retry.didTapRetry(alert)
    }
}
