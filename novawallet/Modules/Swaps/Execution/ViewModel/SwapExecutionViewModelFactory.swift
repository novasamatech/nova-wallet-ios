import Foundation
import Foundation_iOS

protocol SwapExecutionViewModelFactoryProtocol {
    func createInProgressViewModel(
        from quote: AssetExchangeQuote,
        currentOperationIndex: Int,
        currentOperation: String,
        remainedTime: TimeInterval,
        locale: Locale
    ) -> SwapExecutionViewModel

    func createFailedViewModel(
        failure: SwapExecutionState.Failure,
        message: String?,
        locale: Locale
    ) -> SwapExecutionViewModel

    func createCompletedViewModel(
        for date: Date,
        receivedAmount: String,
        isEstimate: Bool,
        viewedAssetSymbol: String?,
        locale: Locale
    ) -> SwapExecutionViewModel

    func createOperationTitles(
        quote: AssetExchangeQuote,
        amountIn: (Int) -> String,
        locale: Locale
    ) -> [String]

    func createStepsViewModel(
        quote: AssetExchangeQuote,
        titles: [String],
        failure: SwapExecutionState.Failure,
        locale: Locale
    ) -> [SwapExecutionStepViewModel]

    func createRunningStepsViewModel(titles: [String], currentIndex: Int) -> [SwapExecutionStepViewModel]

    func createFoldedStepsViewModel(
        quote: AssetExchangeQuote,
        titles: [String],
        summary: SwapExecutionFoldedSummary,
        locale: Locale
    ) -> SwapExecutionFoldedStepsViewModel

    func createOrderViewModel(from context: SwapExecutionOrderContext, locale: Locale) -> SwapExecutionOrderViewModel

    func createExchangeStepsViewModel(
        for presentation: SwapOrderPresentation?,
        locale: Locale
    ) -> [SwapExecutionStepViewModel]

    func createFailureMessage(
        for failure: SwapExecutionState.Failure,
        heldAmount: String,
        isMixed: Bool,
        quote: AssetExchangeQuote,
        locale: Locale
    ) -> String?
}

final class SwapExecutionViewModelFactory {
    let dateFormatter: LocalizableResource<DateFormatter>

    init(dateFormatter: LocalizableResource<DateFormatter> = DateFormatter.shortDateAndTime) {
        self.dateFormatter = dateFormatter
    }
}

extension SwapExecutionViewModelFactory: SwapExecutionViewModelFactoryProtocol {
    func createInProgressViewModel(
        from quote: AssetExchangeQuote,
        currentOperationIndex: Int,
        currentOperation: String,
        remainedTime: TimeInterval,
        locale: Locale
    ) -> SwapExecutionViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let remainedTimeViewModel = CountdownLoadingView.ViewModel(
            duration: UInt(remainedTime.rounded(.up)),
            units: strings.secTimeUnits()
        )

        let details = if quote.metaOperations[currentOperationIndex].label == .exchange {
            operationsDetails(stage: 0, of: currentOperationIndex, locale: locale)
        } else {
            strings.commonOf(
                String(currentOperationIndex + 1),
                strings.commonOperations(format: quote.metaOperations.count)
            )
        }

        return .inProgress(
            .init(
                remainedTimeViewModel: remainedTimeViewModel,
                currentOperation: currentOperation,
                details: details
            )
        )
    }

    func createFailedViewModel(
        failure: SwapExecutionState.Failure,
        message: String?,
        locale: Locale
    ) -> SwapExecutionViewModel {
        let time = dateFormatter.value(for: locale).string(from: failure.date)

        return .failed(.init(time: time, message: message))
    }

    func createCompletedViewModel(
        for date: Date,
        receivedAmount: String,
        isEstimate: Bool,
        viewedAssetSymbol: String?,
        locale: Locale
    ) -> SwapExecutionViewModel {
        let time = dateFormatter.value(for: locale).string(from: date)

        let viewAssetTitle = viewedAssetSymbol.map {
            R.string(preferredLanguages: locale.rLanguages).localizable.swapsExecutionViewToken($0)
        }

        return .completed(
            .init(
                time: time,
                amount: isEstimate ? receivedAmount.approximatelyEqual() : Constants.plusSign + receivedAmount,
                viewAssetTitle: viewAssetTitle
            )
        )
    }
}

private extension SwapExecutionViewModelFactory {
    enum Constants {
        static let plusSign = "+"
    }
}
