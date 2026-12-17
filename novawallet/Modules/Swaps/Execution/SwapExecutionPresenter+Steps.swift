import Foundation

extension SwapExecutionPresenter {
    var mixedExchangeIndex: Int? {
        let operations = quote.metaOperations

        guard operations.count > 1, operations.last?.label == .exchange else {
            return nil
        }

        return operations.count - 1
    }

    var operationTitles: [String] {
        executionViewModelFactory.createOperationTitles(
            quote: quote,
            amountIn: operationAmountIn(at:),
            locale: selectedLocale
        )
    }

    func operationAmountIn(at operationIndex: Int) -> String {
        let operation = quote.metaOperations[operationIndex]
        let settledInput = operationIndex == 0 ? state?.settledAmountIn : nil

        return detailsViewModelFactory.assetViewModel(
            chainAsset: operation.assetIn,
            amount: settledInput ?? operation.amountIn,
            priceData: nil,
            locale: selectedLocale
        ).amount
    }

    func provideRunningSteps(at operationIndex: Int, titles: [String]) {
        let exchangeIndex = mixedExchangeIndex
        let steps: [SwapExecutionStepViewModel] = if let exchangeIndex, operationIndex < exchangeIndex {
            executionViewModelFactory.createRunningStepsViewModel(titles: titles, currentIndex: operationIndex)
        } else if exchangeOperationIndex(matching: operationIndex) != nil {
            executionViewModelFactory.createExchangeStepsViewModel(for: nil, locale: selectedLocale)
        } else {
            []
        }

        let folded = operationIndex == exchangeIndex ? createFoldedStepsViewModel(titles: titles) : nil
        view?.didReceiveSteps(viewModel: .init(folded: folded, steps: steps))
    }

    func provideFailedSteps(for failure: SwapExecutionState.Failure) {
        let steps: [SwapExecutionStepViewModel] = if exchangeOperationIndex(matching: failure.operationIndex) == 0 {
            []
        } else {
            executionViewModelFactory.createStepsViewModel(
                quote: quote,
                titles: operationTitles,
                failure: failure,
                locale: selectedLocale
            )
        }

        view?.didReceiveSteps(viewModel: .init(folded: nil, steps: steps))
    }

    func showFailedTransaction() {
        guard
            let view,
            case let .failed(failure) = state,
            let txHash = failure.txHash else {
            return
        }

        let chain = quote.metaOperations[failure.operationIndex].assetIn.chain

        wireframe.presentTransactionHashOptions(
            from: view,
            transactionHash: txHash,
            explorers: chain.explorers,
            locale: selectedLocale
        )
    }

    func createFoldedStepsViewModel(titles: [String]) -> SwapExecutionFoldedStepsViewModel? {
        guard let exchangeIndex = mixedExchangeIndex else {
            return nil
        }

        return executionViewModelFactory.createFoldedStepsViewModel(
            quote: quote,
            titles: titles,
            summary: SwapExecutionFoldedSummary(
                payAmount: operationAmountIn(at: 0),
                depositAmount: operationAmountIn(at: exchangeIndex),
                completedAt: onChainCompletedAt
            ),
            locale: selectedLocale
        )
    }
}
