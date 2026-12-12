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

    func createExchangeDepositViewModel(at operationIndex: Int, remainedTime: TimeInterval) -> SwapExecutionViewModel? {
        guard let exchangeIndex = exchangeOperationIndex(matching: operationIndex) else {
            return nil
        }

        return executionViewModelFactory.createExchangeDepositViewModel(
            operationIndex: exchangeIndex,
            remainedTime: remainedTime,
            amount: depositAmount(at: exchangeIndex),
            operationTitle: mixedExchangeIndex.map { operationTitles[$0] },
            locale: selectedLocale
        )
    }

    func orderPresentation(for exchange: SwapExecutionState.Exchange) -> SwapOrderPresentation {
        SwapOrderPresentation(
            record: exchange.record,
            receivePrecision: chainAssetOut.asset.precision,
            depositPrecision: quote.metaOperations[exchange.operationIndex].assetIn.asset.precision,
            isConnectionLost: isStatusConnectionLost
        )
    }

    func createOrderViewModel(for exchange: SwapExecutionState.Exchange) -> SwapExecutionOrderViewModel {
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

        let context = SwapExecutionOrderContext(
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
            refundMessage: mixedExchangeIndex == exchange.operationIndex
                ? strings.swapsExchangeMessageMixedRefunded(
                    refundedAmount ?? depositAmount(at: exchange.operationIndex),
                    depositAsset.chain.name,
                    operationAmountIn(at: 0),
                    depositAsset.asset.symbol
                )
                : refundedAmount.map { strings.swapsExchangeMessageRefundedFormat($0) }
                ?? strings.swapsExchangeMessageRefunded(),
            viewedAssetSymbol: wireframe.offersReceivedAssetDetails ? chainAssetOut.asset.symbol : nil
        )

        return executionViewModelFactory.createOrderViewModel(from: context, locale: selectedLocale)
    }

    var exchangeReceivedAmount: Balance? {
        guard case let .exchanging(exchange) = state else {
            return nil
        }

        return orderPresentation(for: exchange).receivedAmount
    }

    func provideExchangeIdViewModel() {
        guard case let .exchanging(exchange) = state else {
            return
        }

        view?.didReceiveExchangeId(orderPresentation(for: exchange).exchangeId)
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

        updateExchangeState(
            .init(operationIndex: operationIndex, recordId: recordId, handedOffAt: Date(), record: nil)
        )

        provideExecutionViewModel()
        provideStepsViewModel()
    }

    func didReceive(record: SwapHistoryRecord) {
        guard case var .exchanging(exchange) = state, exchange.order != record.order else {
            return
        }

        exchange.record = record
        updateExchangeState(exchange)

        provideExecutionViewModel()
        provideStepsViewModel()
        provideExchangeIdViewModel()
        updateSwapAssets()
    }

    func didReceiveStatusConnection(isLost: Bool) {
        guard isStatusConnectionLost != isLost else {
            return
        }

        isStatusConnectionLost = isLost

        provideExecutionViewModel()
    }

    func depositAmount(at operationIndex: Int) -> String {
        let amount = operationAmountIn(at: operationIndex)

        return operationIndex > 0 ? amount.approximatelyEqual() : amount
    }
}
