import Foundation
import NovaAnalytics
import NovaModuleSeam

protocol SubtensorConfirmAnalyticsSource: AnyObject {
    var isHandingOff: Bool { get }
    var tradesUnavailable: Bool { get }
    var waitsForShieldQuote: Bool { get }
    var isPriceMovePending: Bool { get }
}

extension SubtensorConfirmPresenter: SubtensorConfirmAnalyticsSource {
    var isPriceMovePending: Bool { quoteState?.isPriceMoved ?? false }
}

extension SubtensorConfirmPresenter {
    var dataAnalytics: SubtensorDataAnalytics? { nil }
}

final class SubtensorConfirmAnalytics: AnalyticsTracking {
    private enum PriceMoveBanner {
        case shown
        case acknowledged
    }

    private static let reportedValidations: Set<DataValidationId> = [
        .fee,
        .balance,
        .feeReserve,
        .minStake,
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

    weak var source: SubtensorConfirmAnalyticsSource?

    private let model: SubtensorConfirmModel
    private let chainAsset: ChainAsset
    private let funnel: FunnelTracker<SubtensorStakeFunnel>
    private let outcomes = SubtensorValidationOutcomes()
    private let retry = SubtensorDataRetryPairing(screen: .confirm)
    private var priceMoveBanner: PriceMoveBanner?
    private var isAcknowledgementHeld = false

    init(model: SubtensorConfirmModel, chainAsset: ChainAsset) {
        self.model = model
        self.chainAsset = chainAsset

        funnel = FunnelTracker(subject: SubtensorStakeFunnelSubject(), stage: .confirm, proceedsOn: .confirmed)
    }

    deinit {
        switch priceMoveBanner {
        case .shown:
            outcomes.report(.priceMoved, outcome: .cancelled, context: validationContext)
        case .acknowledged:
            outcomes.report(.priceMoved, outcome: .blocked, context: validationContext)
        case .none:
            break
        }
    }
}

private extension SubtensorConfirmAnalytics {
    var isWatchOnly: Bool {
        model.account.chainAccount.type == .watchOnly
    }

    var validationContext: SubtensorValidationOutcomes.Context {
        SubtensorValidationOutcomes.Context(
            flow: model.origin.analyticsFlow,
            stage: .confirm,
            target: model.target.analyticsTarget
        )
    }

    func trackBlocked(_ reason: StakingBlockedReason) {
        trackAnalytics(
            .subtensorStakingBlocked(
                flow: model.origin.analyticsFlow,
                reason: reason,
                walletType: model.account.chainAccount.type.analyticsWalletType,
                target: model.target.analyticsTarget
            )
        )
    }

    func trackScreenOpened() {
        funnel.subject.tracksAbandon = model.origin == .newPosition
        funnel.subject.abandonTarget = model.target.analyticsTarget

        guard isWatchOnly else {
            return
        }

        funnel.markProceeded()
        trackBlocked(.watchOnly)
    }

    func trackConfirmTap() {
        beginTap()

        guard
            !isWatchOnly,
            let source,
            !source.isHandingOff,
            !source.tradesUnavailable,
            source.isPriceMovePending else {
            return
        }

        acknowledgePriceMove(heldForNextTap: source.waitsForShieldQuote)
    }

    func trackConfirmed(_ request: SubtensorOperationResultRequest) {
        funnel.subject.priceMoved = takePriceMoveAcknowledgement()
        funnel.subject.staking = chainAsset.subtensorAnalyticsSubject(for: model.target)
        funnel.subject.mode = model.origin.analyticsStakingMode
        funnel.subject.amount = chainAsset.subtensorAmountBucket(model.amount, price: request.prices.taoPrice)

        funnel.record(.confirmed)
    }

    func beginTap() {
        if priceMoveBanner == .acknowledged, !isAcknowledgementHeld {
            closePriceMoveBanner(.blocked)
        }

        isAcknowledgementHeld = false
    }

    func syncPriceMoveBanner(isShown: Bool) {
        switch (priceMoveBanner, isShown) {
        case (.none, true):
            priceMoveBanner = .shown
        case (.acknowledged, true):
            closePriceMoveBanner(.blocked)
            priceMoveBanner = .shown
        case (.shown, false):
            closePriceMoveBanner(.cancelled)
        case (.shown, true), (.acknowledged, false), (.none, false):
            break
        }
    }

    func acknowledgePriceMove(heldForNextTap: Bool) {
        priceMoveBanner = .acknowledged
        isAcknowledgementHeld = heldForNextTap
    }

    func holdPriceMoveAcknowledgement() {
        guard priceMoveBanner == .acknowledged else {
            return
        }

        isAcknowledgementHeld = true
    }

    func takePriceMoveAcknowledgement() -> Bool {
        guard priceMoveBanner == .acknowledged else {
            return false
        }

        closePriceMoveBanner(.proceeded)

        return true
    }

    func closePriceMoveBanner(_ outcome: StakingValidationOutcome) {
        priceMoveBanner = nil
        isAcknowledgementHeld = false
        outcomes.report(.priceMoved, outcome: outcome, context: validationContext)
    }

    func holdsAcknowledgement(on event: DataValidationEvent) -> Bool {
        switch event {
        case .stopped(.fee, .error), .stopped(.positionsFresh, .error):
            return source?.waitsForShieldQuote ?? false
        case .stopped, .resumed, .released, .asyncOutcome:
            return false
        }
    }

    func isReported(_ event: DataValidationEvent) -> Bool {
        guard case let .stopped(id, _) = event else {
            return true
        }

        return id.map { Self.reportedValidations.contains($0) } ?? false
    }
}

extension SubtensorConfirmAnalytics: SubtensorConfirmPresenterProtocolObserver {
    func observe(_ call: SubtensorConfirmPresenterProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will else {
            return
        }

        switch call {
        case .setup:
            trackScreenOpened()
        case .confirm:
            trackConfirmTap()
        case .selectAccount, .selectValidator, .showSwapRateInfo, .showSlippageInfo, .showAvgBuyPriceInfo,
             .showYouWillEarnInfo, .showNetworkFeeInfo, .toggleShield:
            break
        }
    }
}

extension SubtensorConfirmAnalytics: SubtensorConfirmViewProtocolObserver {
    func observe(_ call: SubtensorConfirmViewProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did, case let .didReceive(viewModel) = call else {
            return
        }

        syncPriceMoveBanner(isShown: viewModel.isPriceMoved)
    }
}

extension SubtensorConfirmAnalytics: SubtensorBaseInteractorOutputProtocolObserver {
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

extension SubtensorConfirmAnalytics: SubtensorErrorPresentableObserver {
    func observe(_ call: SubtensorErrorPresentableCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .presentSubnetTradesUnavailable = call else {
            return
        }

        trackBlocked(.tradesUnavailable)
    }
}

extension SubtensorConfirmAnalytics: SubtensorOperationResultPresentingObserver {
    func observe(_ call: SubtensorOperationResultPresentingCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .showOperationResult(_, request, _) = call else {
            return
        }

        trackConfirmed(request)
    }
}

extension SubtensorConfirmAnalytics: DataValidationObserving {
    func didObserveValidation(_ event: DataValidationEvent, runner: ObjectIdentifier) {
        if holdsAcknowledgement(on: event) {
            holdPriceMoveAcknowledgement()
        }

        guard isReported(event) else {
            return
        }

        outcomes.handle(event, runner: runner, context: validationContext)
    }
}

extension SubtensorConfirmAnalytics: RetryAlertObserving {
    func didPresentRetryAlert(_ alert: RetryAlertId) {
        retry.didPresentRetryAlert(alert)
    }

    func didTapRetry(_ alert: RetryAlertId) {
        retry.didTapRetry(alert)
    }
}
