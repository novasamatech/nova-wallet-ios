import Foundation
import Foundation_iOS

enum SwapOperationStage: Int, CaseIterable {
    case deposit
    case confirmation
    case sending

    var completionState: ExchangerOrderState {
        switch self {
        case .deposit:
            return .confirming
        case .confirmation:
            return .exchanging
        case .sending:
            return .completed
        }
    }
}

struct SwapOperationStepsFactory {
    let timeFormatter: LocalizableResource<DateFormatter>

    init(timeFormatter: LocalizableResource<DateFormatter> = DateFormatter.txHistory) {
        self.timeFormatter = timeFormatter
    }

    static func completedStages(of order: ExchangerOrderRecord) -> Int {
        let lastCompleted = SwapOperationStage.allCases.last { stage in
            let state = stage.completionState
            return order.state == state || order.tracked.stageReachedAt[state.rawValue] != nil
        }

        return lastCompleted.map { $0.rawValue + 1 } ?? 0
    }

    func createSteps(
        for order: ExchangerOrderRecord,
        directSwapCreatedAt: Date? = nil,
        refundDetails: String?,
        locale: Locale
    ) -> [SwapExecutionStepViewModel] {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let stages = SwapOperationStage.allCases
        let completed = Self.completedStages(of: order)

        let depositStartedAt = order.tracked.createdAt ??
            directSwapCreatedAt ??
            order.tracked.stageReachedAt[ExchangerOrderState.awaitingDeposit.rawValue]

        let entryDates = [depositStartedAt] + stages.map { order.tracked.stageReachedAt[$0.completionState.rawValue] }
        let formatter = timeFormatter.value(for: locale)

        let doneSteps = stages.prefix(completed).map { stage in
            let time: String?
            if let date = entryDates[stage.rawValue] {
                time = formatter.string(from: date)
            } else {
                let next = entryDates.dropFirst(stage.rawValue + 1).compactMap { $0 }.min()
                time = next.map { formatter.string(from: $0).approximatelyEqual() }
            }

            return SwapExecutionStepViewModel(title: title(for: stage, locale: locale), status: .done, time: time)
        }

        guard completed < stages.count else {
            return doneSteps
        }

        let current = stages[completed]
        let remaining = notRunSteps(after: completed, locale: locale)

        switch order.state {
        case .onHold:
            let details = strings.swapsExchangeStepOnHold()

            return doneSteps + [
                .init(title: strings.swapsExchangeStatusOnHold(), status: .attention(details: details))
            ] + remaining
        case .refunded:
            return doneSteps + [
                .init(title: strings.swapsExchangeStatusRefunded(), status: .refunded(details: refundDetails))
            ]
        case .failed:
            let details = strings.swapsExchangeStepFailedFormat(order.orderId)

            return doneSteps + [
                .init(
                    title: strings.transactionStatusFailed(),
                    status: .failed(details: details, fundsLocation: nil, canViewTransaction: false)
                )
            ]
        case .expired:
            let details = current == .deposit ? strings.swapsExchangeStepExpired() : nil

            return doneSteps + [failedStep(for: current, details: details, locale: locale)] + remaining
        case .awaitingDeposit where order.isDepositProvenAbsent:
            return doneSteps + [failedStep(for: current, details: nil, locale: locale)] + remaining
        case .awaitingDeposit, .confirming, .exchanging, .unknown, .unrecognized, .completed:
            return doneSteps + [.init(title: title(for: current, locale: locale), status: .inProgress)] + remaining
        }
    }
}

extension SwapOperationStepsFactory {
    func createDepositingSteps(locale: Locale) -> [SwapExecutionStepViewModel] {
        [SwapExecutionStepViewModel(title: title(for: .deposit, locale: locale), status: .inProgress)] +
            notRunSteps(after: SwapOperationStage.deposit.rawValue, locale: locale)
    }
}

private extension SwapOperationStepsFactory {
    func title(for stage: SwapOperationStage, locale: Locale) -> String {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        switch stage {
        case .deposit:
            return strings.swapsExchangeStepDeposit()
        case .confirmation:
            return strings.swapsExchangeStepConfirmation()
        case .sending:
            return strings.swapsExchangeStepSending()
        }
    }

    func failedStep(
        for stage: SwapOperationStage,
        details: String?,
        locale: Locale
    ) -> SwapExecutionStepViewModel {
        SwapExecutionStepViewModel(
            title: title(for: stage, locale: locale),
            status: .failed(details: details, fundsLocation: nil, canViewTransaction: false)
        )
    }

    func notRunSteps(after index: Int, locale: Locale) -> [SwapExecutionStepViewModel] {
        SwapOperationStage.allCases.dropFirst(index + 1).map { stage in
            SwapExecutionStepViewModel(
                title: title(for: stage, locale: locale),
                status: .notRun(number: String(stage.rawValue + 1))
            )
        }
    }
}
