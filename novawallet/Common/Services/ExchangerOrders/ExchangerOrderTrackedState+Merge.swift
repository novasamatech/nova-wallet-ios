import Foundation

enum ExchangerOrderCheckOutcome {
    case updated(ExchangerOrderTrackedState)
    case failed
    case removed
}

extension ExchangerOrderTrackedState {
    func resolving(
        _ result: Result<ExchangerOrderStatus, Error>?,
        orderId: String,
        now: Date
    ) -> ExchangerOrderCheckOutcome {
        switch result {
        case let .success(status):
            return .updated(status.orderId == orderId ? merging(status, now: now) : markingNotFound(now: now))
        case let .failure(error as ExchangerApiError):
            switch error {
            case .orderNotFound, .invalidRequest, .contractMismatch:
                return .updated(markingNotFound(now: now))
            default:
                return .failed
            }
        default:
            return .failed
        }
    }

    func merging(_ status: ExchangerOrderStatus, now: Date) -> ExchangerOrderTrackedState {
        var merged = self

        if !state.isFinal {
            merged.state = status.state
        }

        merged.pollAfterSeconds = ExchangerOrderSchedule.pollInterval(answer: status.pollAfterSeconds)
        merged.nextCheckAt = now.addingTimeInterval(TimeInterval(merged.pollAfterSeconds))
        merged.createdAt = status.createdAt ?? createdAt
        merged.updatedAt = status.updatedAt ?? updatedAt
        merged.payAmountActual = status.payAmount.actual ?? payAmountActual
        merged.receiveExpected = status.receiveAmount.expected ?? receiveExpected
        merged.receiveActual = status.receiveAmount.actual ?? receiveActual
        merged.providerDepositTxHash = status.depositTxHash ?? providerDepositTxHash
        merged.payoutTxHash = status.payoutTxHash ?? payoutTxHash
        merged.refundAmount = status.refund.amount ?? refundAmount
        merged.refundTxHash = status.refund.txHash ?? refundTxHash
        merged.stageReachedAt[merged.state.rawValue] = stageReachedAt[merged.state.rawValue] ?? now
        merged.notFoundSince = nil
        merged.notFoundLastAt = nil
        merged.notFoundCount = 0

        return merged
    }

    var isStatusUnavailable: Bool {
        guard let notFoundSince, let notFoundLastAt else {
            return false
        }

        return notFoundCount >= ExchangerOrderSchedule.notFoundLimit &&
            notFoundLastAt.timeIntervalSince(notFoundSince) >= ExchangerOrderSchedule.notFoundSpan
    }

    func isCheckDue(at now: Date) -> Bool {
        !state.isFinal && checkDate(at: now) <= now
    }

    func checkDate(at now: Date) -> Date {
        min(nextCheckAt, now.addingTimeInterval(TimeInterval(ExchangerOrderSchedule.maxPoll)))
    }

    func retryDate(isObserved: Bool, now: Date) -> Date {
        let interval = ExchangerOrderSchedule.pollInterval(answer: pollAfterSeconds)

        return now.addingTimeInterval(isObserved ? ExchangerOrderSchedule.observedRetryDelay : TimeInterval(interval))
    }

    func markingNotFound(now: Date) -> ExchangerOrderTrackedState {
        var marked = self
        marked.notFoundSince = notFoundSince ?? now
        marked.notFoundLastAt = now
        marked.notFoundCount = notFoundCount + 1
        marked.nextCheckAt = retryDate(isObserved: false, now: now)

        return marked
    }
}

enum ExchangerOrderSchedule {
    static let notFoundLimit = 3
    static let notFoundSpan: TimeInterval = 10 * 60
    static let observedRetryDelay: TimeInterval = 10
    static let lostConnectionStreak = 5
    static let defaultPoll = 60
    static let minPoll = 5
    static let maxPoll = 3600

    static func pollInterval(answer: Int?) -> Int {
        min(max(answer ?? defaultPoll, minPoll), maxPoll)
    }
}
