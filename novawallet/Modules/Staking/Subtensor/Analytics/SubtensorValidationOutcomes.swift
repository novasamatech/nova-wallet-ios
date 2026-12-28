import Foundation
import NovaAnalytics

final class SubtensorValidationOutcomes: AnalyticsTracking {
    struct Context {
        let flow: StakingFlow
        let stage: StakingValidationStage
        let target: StakingAnalyticsTarget?
    }

    private let mutex = NSLock()
    private var runners: [ObjectIdentifier: RunnerState] = [:]

    func handle(_ event: DataValidationEvent, runner: ObjectIdentifier, context: @autoclosure () -> Context) {
        let reports = apply(event, runner: runner, context: context)

        for item in reports {
            report(item.kind, outcome: item.outcome, context: item.context)
        }
    }

    func report(_ kind: StakingValidationKind, outcome: StakingValidationOutcome, context: Context) {
        trackAnalytics(
            .subtensorValidationShown(
                flow: context.flow,
                kind: kind,
                stage: context.stage,
                outcome: outcome,
                target: context.target
            )
        )
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func kind(for id: DataValidationId) -> StakingValidationKind? {
        switch id {
        case .fee:
            return .feeInProgress
        case .balance, .sellExceedsAvailable:
            return .insufficientBalance
        case .feeReserve:
            return .feeReserve
        case .minStake, .sellBelowMinimumOut:
            return .minStake
        case .quoteAvailable:
            return .liquidity
        case .slippageTolerance:
            return .orderTooLarge
        case .priceImpact:
            return .priceImpact
        case .positionsFresh:
            return .staleData
        case .rootUnlockInterval, .sellRemainderErased:
            return .holdLocked
        case .sellRemainderSwept:
            return .dustRemainder
        case .tradesAvailable, .realtimeQuote, .claimNotPending:
            return nil
        }
    }

    static func isReported(_ event: DataValidationEvent, allowlist: Set<DataValidationId>) -> Bool {
        guard case let .stopped(id?, _) = event, kind(for: id) != nil else {
            return true
        }

        return allowlist.contains(id)
    }
}

private extension SubtensorValidationOutcomes {
    struct Report {
        let kind: StakingValidationKind
        let outcome: StakingValidationOutcome
        let context: Context
    }

    struct RunnerState {
        let context: Context
        var pendingKind: StakingValidationKind?

        mutating func apply(_ event: DataValidationEvent) -> [Report] {
            switch event {
            case let .stopped(id, problem):
                guard let kind = id.flatMap(SubtensorValidationOutcomes.kind(for:)) else {
                    return []
                }

                switch problem {
                case .error:
                    return [Report(kind: kind, outcome: .blocked, context: context)]
                case .warning:
                    return show(kind)
                case .asyncProcess:
                    return []
                }
            case .resumed:
                return proceed()
            case .asyncOutcome(.rateUpdateShown):
                return show(.rateUpdated)
            case .asyncOutcome(.liquidityUnavailable):
                return [Report(kind: .liquidity, outcome: .blocked, context: context)]
            case .released:
                return cancelPending()
            }
        }

        mutating func show(_ kind: StakingValidationKind) -> [Report] {
            guard pendingKind != kind else {
                return []
            }

            let reports = cancelPending()
            pendingKind = kind

            return reports
        }

        mutating func proceed() -> [Report] {
            guard let pendingKind else {
                return []
            }

            self.pendingKind = nil

            return [Report(kind: pendingKind, outcome: .proceeded, context: context)]
        }

        func cancelPending() -> [Report] {
            pendingKind.map { [Report(kind: $0, outcome: .cancelled, context: context)] } ?? []
        }
    }

    func apply(_ event: DataValidationEvent, runner: ObjectIdentifier, context: () -> Context) -> [Report] {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        if case .released = event {
            return runners.removeValue(forKey: runner)?.cancelPending() ?? []
        }

        var state = runners[runner] ?? RunnerState(context: context(), pendingKind: nil)
        let reports = state.apply(event)
        runners[runner] = state

        return reports
    }
}
