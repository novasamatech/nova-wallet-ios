import Foundation

extension SwapExecutionPresenter {
    func createRepeatInitState() -> SwapSetupInitState? {
        let failedIndex: Int
        let order: ExchangerOrderRecord?

        switch state {
        case let .failed(failure):
            failedIndex = failure.operationIndex
            order = nil
        case let .exchanging(exchange) where exchange.order?.state.isFinal == true:
            failedIndex = exchange.operationIndex
            order = exchange.order
        case .exchanging, .inProgress, .completed, nil:
            return nil
        }

        let failedStepPayAsset = quote.metaOperations[failedIndex].assetIn

        guard quote.hasExchangeOperation else {
            return SwapSetupInitState(payChainAsset: failedStepPayAsset, receiveChainAsset: chainAssetOut)
        }

        let prefill = SwapRepeatPrefill.resolve(
            routeKind: mixedExchangeIndex != nil ? .mixed : .exchanger,
            payAsset: chainAssetIn.chainAssetId,
            order: order,
            failedStepPayAsset: failedStepPayAsset.chainAssetId
        )

        guard case let .fromAsset(assetId) = prefill else {
            return SwapSetupInitState(
                payChainAsset: chainAssetIn,
                receiveChainAsset: chainAssetOut,
                amount: quote.route.amountIn.decimal(assetInfo: chainAssetIn.assetDisplayInfo),
                direction: .sell
            )
        }

        let payAsset = quote.metaOperations.flatMap { [$0.assetIn, $0.assetOut] }.first { $0.chainAssetId == assetId }

        return SwapSetupInitState(payChainAsset: payAsset ?? failedStepPayAsset, receiveChainAsset: chainAssetOut)
    }

    func exchangeOperationIndex(matching operationIndex: Int) -> Int? {
        guard
            quote.metaOperations.indices.contains(operationIndex),
            quote.metaOperations[operationIndex].label == .exchange else {
            return nil
        }

        return operationIndex
    }

    func orderPresentation(for exchange: SwapExecutionState.Exchange) -> SwapOrderPresentation {
        SwapOrderPresentation(
            record: exchange.record,
            receivePrecision: chainAssetOut.asset.precision,
            depositPrecision: quote.metaOperations[exchange.operationIndex].assetIn.asset.precision,
            isConnectionLost: isStatusConnectionLost
        )
    }

    func provideOrderViewModel(for exchange: SwapExecutionState.Exchange, executionOnly: Bool = false) {
        let context = createOrderContext(for: exchange)
        let model = executionViewModelFactory.createOrderViewModel(from: context, locale: selectedLocale)
        view?.didReceiveExecution(viewModel: model.execution)

        guard !executionOnly else {
            return
        }

        let folded = context.presentation.isRunning ? context.mixedTitles.flatMap(createFoldedStepsViewModel) : nil
        view?.didReceiveSteps(viewModel: .init(folded: folded, steps: model.steps))
        view?.didReceiveExchangeId(model.exchangeId)
    }

    func activateContactSupport() {
        wireframe.showExchangerSupport(from: view)
    }

    func copyExchangeId() {
        guard case let .exchanging(exchange) = state, let orderId = exchange.order?.orderId else {
            return
        }

        wireframe.copyValue(from: view, value: orderId, locale: selectedLocale)
    }
}

extension SwapExecutionPresenter {
    func didHandOff(to recordId: UUID) {
        guard case let .inProgress(operationIndex) = state else {
            return
        }

        clearTimer()

        updateExchangeState(.init(operationIndex: operationIndex, recordId: recordId, record: nil))
    }

    func didReceive(record: SwapHistoryRecord) {
        guard
            case var .exchanging(exchange) = state,
            exchange.recordId == record.localId,
            exchange.record != record else {
            return
        }

        exchange.record = record
        updateExchangeState(exchange)
        updateSwapAssets()
    }

    func didReceiveStatusConnection(isLost: Bool) {
        guard case let .exchanging(exchange) = state, isStatusConnectionLost != isLost else {
            return
        }

        isStatusConnectionLost = isLost

        provideOrderViewModel(for: exchange, executionOnly: true)
    }

    func depositAmount(at operationIndex: Int) -> String {
        let amount = operationAmountIn(at: operationIndex)

        return operationIndex > 0 ? amount.approximatelyEqual() : amount
    }
}

private extension SwapExecutionPresenter {
    func createOrderContext(for exchange: SwapExecutionState.Exchange) -> SwapExecutionOrderContext {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable
        let presentation = orderPresentation(for: exchange)
        let depositAsset = quote.metaOperations[exchange.operationIndex].assetIn
        let refundedAmount = presentation.refundedAmount.map {
            detailsViewModelFactory.assetViewModel(
                chainAsset: depositAsset,
                amount: $0,
                priceData: nil,
                locale: selectedLocale
            ).amount
        }

        return SwapExecutionOrderContext(
            presentation: presentation,
            operationIndex: exchange.operationIndex,
            mixedTitles: mixedExchangeIndex.map { _ in operationTitles },
            duration: quote.exchangerDetails?.durationMinutes.map {
                detailsViewModelFactory.exchangerExecutionTimeViewModel(from: $0, locale: selectedLocale)
            },
            receivedAmount: detailsViewModelFactory.assetViewModel(
                chainAsset: chainAssetOut,
                amount: presentation.receivedAmount ?? netAmountOut,
                priceData: nil,
                locale: selectedLocale
            ).amount,
            refundDetails: refundedAmount.map { strings.swapsExchangeStepRefundedFormat($0, depositAsset.chain.name) },
            refundMessage: SwapOrderPresentation.refundMessage(
                amount: refundedAmount,
                token: depositAsset.asset.symbol,
                network: depositAsset.chain.name,
                originalPayment: mixedExchangeIndex == exchange.operationIndex ? operationAmountIn(at: 0) : nil,
                locale: selectedLocale
            ),
            viewedAssetSymbol: wireframe.offersReceivedAssetDetails ? chainAssetOut.asset.symbol : nil
        )
    }
}
