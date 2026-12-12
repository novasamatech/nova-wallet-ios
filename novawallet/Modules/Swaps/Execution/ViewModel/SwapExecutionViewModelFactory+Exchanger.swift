import Foundation

struct SwapExecutionOrderContext {
    let presentation: SwapOrderPresentation
    let operationIndex: Int
    let mixedTitles: [String]?
    let duration: String?
    let receivedAmount: String
    let refundDetails: String?
    let refundMessage: String
    let viewedAssetSymbol: String?
}

struct SwapExecutionOrderViewModel {
    let execution: SwapExecutionViewModel
    let steps: [SwapExecutionStepViewModel]
    let exchangeId: String?
}

extension SwapExecutionViewModelFactory {
    func createExchangeDepositViewModel(
        operationIndex: Int,
        remainedTime: TimeInterval,
        amount: String,
        operationTitle: String?,
        locale: Locale
    ) -> SwapExecutionViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        return .inProgress(
            .init(
                remainedTimeViewModel: CountdownLoadingView.ViewModel(
                    duration: UInt(remainedTime.rounded(.up)),
                    units: strings.secTimeUnits()
                ),
                currentOperation: operationTitle ?? strings.swapsExecutionTransferDetails(
                    amount,
                    ExchangerProviderInfo.name
                ),
                details: operationsDetails(stage: 0, of: operationIndex, locale: locale)
            )
        )
    }

    func createOrderViewModel(from context: SwapExecutionOrderContext, locale: Locale) -> SwapExecutionOrderViewModel {
        let presentation = context.presentation

        guard let order = presentation.order, !presentation.isRunning else {
            let steps = createExchangeStepsViewModel(for: presentation.order, locale: locale)
            let waiting = createWaitingViewModel(for: context, steps: steps, locale: locale)

            return .init(execution: waiting, steps: steps, exchangeId: presentation.exchangeId)
        }

        let date = order.tracked.updatedAt ?? Date()

        guard presentation.status != .completed else {
            let completed = createCompletedViewModel(
                for: date,
                receivedAmount: context.receivedAmount,
                isEstimate: presentation.receivedAmount == nil,
                viewedAssetSymbol: context.viewedAssetSymbol,
                locale: locale
            )

            return .init(execution: completed, steps: [], exchangeId: presentation.exchangeId)
        }

        let outcome = SwapExecutionViewModel.ExchangeOutcome(
            status: presentation.status,
            time: dateFormatter.value(for: locale).string(from: date),
            message: presentation.status == .refunded ? context.refundMessage : presentation.message(locale: locale),
            offersSupport: presentation.offersSupport
        )

        let steps = context.mixedTitles.map {
            createMixedOutcomeStepsViewModel(
                titles: $0,
                order: order,
                refundDetails: context.refundDetails,
                locale: locale
            )
        } ?? []

        return .init(execution: .exchangeOutcome(outcome), steps: steps, exchangeId: presentation.exchangeId)
    }

    func createExchangeStepsViewModel(
        for order: ExchangerOrderRecord?,
        locale: Locale
    ) -> [SwapExecutionStepViewModel] {
        guard let order else {
            return SwapOperationStepsFactory().createDepositingSteps(locale: locale)
        }

        return SwapOperationStepsFactory().createSteps(for: order, refundDetails: nil, locale: locale)
    }

    func createFailureMessage(
        for failure: SwapExecutionState.Failure,
        heldAmount: String,
        isMixed: Bool,
        quote: AssetExchangeQuote,
        locale: Locale
    ) -> String? {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let operation = quote.metaOperations[failure.operationIndex]
        let heldNetwork = operation.assetIn.chain.name
        let receiveNetwork = operation.assetOut.chain.name
        let isMixedFollowUp = isMixed && failure.operationIndex > 0 && failure.txHash == nil
        let isReplaced = if case .dropped = failure.error as? EvmTransactionMonitorError { true } else { false }

        switch operation.label {
        case .exchange:
            let message = SwapOrderPresentation.depositFailedMessage(
                amount: heldAmount,
                network: heldNetwork,
                isMixed: isMixed,
                hasTxHash: failure.txHash != nil,
                isReplaced: isReplaced,
                locale: locale
            )

            let cause = createStopCause(for: failure.error, receiveNetwork: receiveNetwork, locale: locale)

            return [cause, message].compactMap { $0 }.joined(with: .space)
        case .transfer where isMixedFollowUp:
            return strings.swapsExchangeMessageMixedTransferFailed(receiveNetwork, heldAmount, heldNetwork)
        case .swap where isMixedFollowUp:
            return strings.swapsExchangeMessageMixedSwapFailed(heldNetwork, heldAmount, heldNetwork)
        case .transfer, .swap:
            return nil
        }
    }
}

private extension SwapExecutionViewModelFactory {
    func createStopCause(for error: Error, receiveNetwork: String, locale: Locale) -> String? {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        if case .regionRefused = error as? ExchangerApiError {
            return strings.swapsExchangerRegionUnavailable()
        }

        if error as? ExchangerApiError == .invalidAddress {
            return strings.swapsExchangeMessageCauseInvalidAddress(receiveNetwork)
        }

        if error as? ExchangerOrderVerificationError == .amountsOutOfBand {
            return strings.swapsExchangeMessageCauseRateMoved()
        }

        return nil
    }

    func createWaitingViewModel(
        for context: SwapExecutionOrderContext,
        steps: [SwapExecutionStepViewModel],
        locale: Locale
    ) -> SwapExecutionViewModel {
        let presentation = context.presentation
        let completedStages = presentation.order.map(SwapOperationStepsFactory.completedStages(of:)) ?? 0
        let currentStage = min(completedStages, SwapOperationStage.allCases.count - 1)
        let isStatusUnavailable = presentation.status == .statusUnavailable
        let operations = operationsDetails(stage: currentStage, of: context.operationIndex, locale: locale)

        let stage = if isStatusUnavailable {
            R.string(preferredLanguages: locale.rLanguages).localizable.swapsExchangeStatusUnavailable()
        } else {
            steps.indices.contains(currentStage) ? steps[currentStage].title : ""
        }

        return .waiting(
            .init(
                currentStage: stage,
                details: ([operations] + [context.duration].compactMap { $0 }).joined(with: .middleDot),
                isStatusUnavailable: isStatusUnavailable,
                alert: presentation.message(locale: locale) ?? presentation.connectionMessage(locale: locale)
            )
        )
    }

    func operationsDetails(stage: Int, of exchangeIndex: Int, locale: Locale) -> String {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        guard exchangeIndex > 0 else {
            let total = strings.commonOperations(format: SwapOperationStage.allCases.count)
            return strings.commonOf(String(stage + 1), total)
        }

        let total = exchangeIndex + 1

        return strings.commonOf(String(total), strings.commonOperations(format: total))
    }
}
