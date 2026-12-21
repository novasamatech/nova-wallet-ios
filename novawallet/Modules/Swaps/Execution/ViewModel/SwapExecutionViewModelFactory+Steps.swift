import Foundation
import Foundation_iOS

extension SwapExecutionViewModelFactory {
    func createStepsViewModel(
        quote: AssetExchangeQuote,
        titles: [String],
        failure: SwapExecutionState.Failure,
        locale: Locale
    ) -> [SwapExecutionStepViewModel] {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        return quote.metaOperations.enumerated().map { index, operation in
            let isExchange = operation.label == .exchange
            let fundsLocation = isExchange ? nil : createFundsLocation(for: operation, failure: failure, locale: locale)

            let status: SwapExecutionStepViewModel.Status = if index < failure.operationIndex {
                .done
            } else if index == failure.operationIndex {
                .failed(
                    details: failure.getErrorDetails(for: locale),
                    fundsLocation: fundsLocation,
                    canViewTransaction: failure.txHash != nil
                )
            } else {
                .notRun(number: String(index + 1))
            }

            return SwapExecutionStepViewModel(
                title: titles[index],
                status: status,
                subtitle: index > failure.operationIndex && isExchange ? strings.swapsExchangeStepNotStarted() : nil
            )
        }
    }

    func createOperationTitles(
        quote: AssetExchangeQuote,
        amountIn: (Int) -> String,
        locale: Locale
    ) -> [String] {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let showsAmounts = quote.hasExchangeOperation

        return quote.metaOperations.enumerated().map { index, operation in
            let input = showsAmounts ? amountIn(index) : operation.assetIn.asset.symbol

            switch operation.label {
            case .swap:
                return strings.swapsExecutionSwapDetails(
                    input,
                    operation.assetOut.asset.symbol,
                    operation.assetOut.chain.name
                )
            case .transfer:
                return strings.swapsExecutionTransferDetails(input, operation.assetOut.chain.name)
            case .exchange where index == 0:
                return strings.swapsExecutionTransferDetails(input, ExchangerProviderInfo.name)
            case .exchange:
                return strings.swapsExecutionExchangeDetails(input, operation.assetOut.asset.symbol)
            }
        }
    }

    func createRunningStepsViewModel(titles: [String], currentIndex: Int) -> [SwapExecutionStepViewModel] {
        titles.enumerated().map { index, title in
            let status: SwapExecutionStepViewModel.Status = if index < currentIndex {
                .done
            } else if index == currentIndex {
                .inProgress
            } else {
                .notRun(number: String(index + 1))
            }

            return SwapExecutionStepViewModel(title: title, status: status)
        }
    }

    func createMixedOutcomeStepsViewModel(
        titles: [String],
        order: ExchangerOrderRecord,
        refundDetails: String?,
        locale: Locale
    ) -> [SwapExecutionStepViewModel] {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        let exchangeStatus: SwapExecutionStepViewModel.Status? = switch order.state {
        case .refunded:
            .refunded(details: refundDetails)
        case .failed:
            .failed(
                details: strings.swapsExchangeStepFailedFormat(order.orderId),
                fundsLocation: nil,
                canViewTransaction: false
            )
        case .onHold, .expired, .completed, .awaitingDeposit, .confirming, .exchanging, .unknown, .unrecognized:
            nil
        }

        guard let exchangeStatus else {
            return []
        }

        let onChainSteps = titles.dropLast().map { SwapExecutionStepViewModel(title: $0, status: .done) }
        let exchangeSteps = titles.last.map { [SwapExecutionStepViewModel(title: $0, status: exchangeStatus)] } ?? []

        return onChainSteps + exchangeSteps
    }

    func createFoldedStepsViewModel(
        quote: AssetExchangeQuote,
        titles: [String],
        summary: SwapExecutionFoldedSummary,
        locale: Locale
    ) -> SwapExecutionFoldedStepsViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let exchangeIndex = quote.metaOperations.count - 1
        let steps = titles.prefix(exchangeIndex).map { SwapExecutionStepViewModel(title: $0, status: .done) }

        let networks = quote.metaOperations.prefix(exchangeIndex)
            .flatMap { [$0.assetIn.chain.name, $0.assetOut.chain.name] }
            .reduce(into: [String]()) { names, name in
                if !names.contains(name) {
                    names.append(name)
                }
            }

        guard let lastNetwork = networks.last, networks.count > 1 else {
            return SwapExecutionFoldedStepsViewModel(summary: nil, steps: steps)
        }

        let summaryStep = SwapExecutionStepViewModel(
            title: strings.swapsExecutionFoldedNetworks(
                Array(networks.dropLast()).joined(with: .commaSpace),
                lastNetwork
            ),
            status: .done,
            time: summary.completedAt.map { stepTimeFormatter.value(for: locale).string(from: $0) },
            subtitle: strings.swapsExecutionFoldedSummary(
                summary.payAmount,
                summary.depositAmount,
                strings.commonOperations(format: exchangeIndex)
            )
        )

        return SwapExecutionFoldedStepsViewModel(summary: summaryStep, steps: steps)
    }
}

struct SwapExecutionFoldedSummary {
    let payAmount: String
    let depositAmount: String
    let completedAt: Date?
}

private extension SwapExecutionViewModelFactory {
    var stepTimeFormatter: LocalizableResource<DateFormatter> {
        DateFormatter.txHistory
    }

    func createFundsLocation(
        for operation: AssetExchangeMetaOperationProtocol,
        failure: SwapExecutionState.Failure,
        locale: Locale
    ) -> String? {
        guard failure.operationIndex > 0, failure.txHash == nil else {
            return nil
        }

        return R.string(preferredLanguages: locale.rLanguages).localizable.swapsExecutionFundsLocation(
            operation.assetIn.asset.symbol,
            operation.assetIn.chain.name
        )
    }
}
