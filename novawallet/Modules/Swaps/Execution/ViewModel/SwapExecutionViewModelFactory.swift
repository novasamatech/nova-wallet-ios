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
        amountsIn: [String]?,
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

    func createExchangeDepositViewModel(
        operationIndex: Int,
        remainedTime: TimeInterval,
        amount: String,
        operationTitle: String?,
        locale: Locale
    ) -> SwapExecutionViewModel

    func createOrderViewModel(from context: SwapExecutionOrderContext, locale: Locale) -> SwapExecutionOrderViewModel

    func createExchangeStepsViewModel(for order: ExchangerOrderRecord?, locale: Locale) -> [SwapExecutionStepViewModel]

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

    func createOperationDetails(
        _ operation: AssetExchangeMetaOperationProtocol,
        locale: Locale
    ) -> String {
        switch operation.label {
        case .transfer:
            return R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.swapsExecutionTransferDetails(operation.assetIn.asset.symbol, operation.assetOut.chain.name)
        case .swap:
            return R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.swapsExecutionSwapDetails(
                operation.assetIn.asset.symbol,
                operation.assetOut.asset.symbol,
                operation.assetOut.chain.name
            )
        case .exchange:
            return R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.swapsExecutionTransferDetails(operation.assetIn.asset.symbol, ExchangerProviderInfo.name)
        }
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
        let remainedTimeViewModel = CountdownLoadingView.ViewModel(
            duration: UInt(remainedTime.rounded(.up)),
            units: R.string(preferredLanguages: locale.rLanguages).localizable.secTimeUnits()
        )

        let totalOperations = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonOperations(format: quote.metaOperations.count)

        let details = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.commonOf(
            String(currentOperationIndex + 1),
            totalOperations
        )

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
