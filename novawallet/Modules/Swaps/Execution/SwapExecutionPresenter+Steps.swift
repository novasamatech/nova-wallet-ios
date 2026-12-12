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
        let amountsIn = mixedExchangeIndex.map { _ in
            quote.metaOperations.indices.map { operationAmountIn(at: $0) }
        }

        return executionViewModelFactory.createOperationTitles(
            quote: quote,
            amountsIn: amountsIn,
            locale: selectedLocale
        )
    }

    func operationAmountIn(at operationIndex: Int) -> String {
        let operation = quote.metaOperations[operationIndex]

        return detailsViewModelFactory.assetViewModel(
            chainAsset: operation.assetIn,
            amount: operation.amountIn,
            priceData: nil,
            locale: selectedLocale
        ).amount
    }

    func provideStepsViewModel() {
        let steps: [SwapExecutionStepViewModel] = switch state {
        case let .inProgress(operationIndex):
            if let exchangeIndex = mixedExchangeIndex, operationIndex < exchangeIndex {
                executionViewModelFactory.createRunningStepsViewModel(
                    titles: operationTitles,
                    currentIndex: operationIndex
                )
            } else if exchangeOperationIndex(matching: operationIndex) != nil {
                executionViewModelFactory.createExchangeStepsViewModel(for: nil, locale: selectedLocale)
            } else {
                []
            }
        case let .failed(failure) where exchangeOperationIndex(matching: failure.operationIndex) != 0:
            executionViewModelFactory.createStepsViewModel(
                quote: quote,
                titles: operationTitles,
                failure: failure,
                locale: selectedLocale
            )
        case let .exchanging(exchange):
            createOrderViewModel(for: exchange).steps
        case .failed, .completed, nil:
            []
        }

        view?.didReceiveSteps(viewModel: .init(folded: createFoldedStepsViewModel(), steps: steps))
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
}

private extension SwapExecutionPresenter {
    func createFoldedStepsViewModel() -> SwapExecutionFoldedStepsViewModel? {
        guard let exchangeIndex = mixedExchangeIndex else {
            return nil
        }

        let isExchangeRunning = switch state {
        case let .inProgress(operationIndex):
            operationIndex == exchangeIndex
        case let .exchanging(exchange):
            orderPresentation(for: exchange).isRunning
        case .failed, .completed, nil:
            false
        }

        guard isExchangeRunning else {
            return nil
        }

        return executionViewModelFactory.createFoldedStepsViewModel(
            quote: quote,
            titles: operationTitles,
            summary: SwapExecutionFoldedSummary(
                payAmount: operationAmountIn(at: 0),
                depositAmount: operationAmountIn(at: exchangeIndex),
                completedAt: onChainCompletedAt
            ),
            locale: selectedLocale
        )
    }
}
