import Foundation
import Foundation_iOS

protocol SwapOperationViewModelFactoryProtocol {
    func createViewModel(from context: SwapOperationContext, locale: Locale) -> SwapOperationViewModel
}

final class SwapOperationViewModelFactory {
    let balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol
    let detailsViewModelFactory: SwapDetailsViewModelFactoryProtocol
    let stepsFactory: SwapOperationStepsFactory
    let dateFormatter: LocalizableResource<DateFormatter>

    init(
        balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol,
        detailsViewModelFactory: SwapDetailsViewModelFactoryProtocol,
        stepsFactory: SwapOperationStepsFactory = SwapOperationStepsFactory(),
        dateFormatter: LocalizableResource<DateFormatter> = DateFormatter.txDetails
    ) {
        self.balanceViewModelFactoryFacade = balanceViewModelFactoryFacade
        self.detailsViewModelFactory = detailsViewModelFactory
        self.stepsFactory = stepsFactory
        self.dateFormatter = dateFormatter
    }
}

extension SwapOperationViewModelFactory: SwapOperationViewModelFactoryProtocol {
    func createViewModel(from context: SwapOperationContext, locale: Locale) -> SwapOperationViewModel {
        let record = context.record
        let order = context.order
        let receiveAmount = context.receivedAmount ?? record.amountOutEstimate
        let isReceiveFinal = context.receivedAmount != nil
        let refund = refundDetails(context, locale: locale)

        return SwapOperationViewModel(
            time: dateFormatter.value(for: locale).string(from: record.createdAt),
            status: context.status,
            amount: createAmount(from: context, locale: locale),
            details: OperationSwapViewModel(
                assetIn: createAsset(context.payAsset, amount: record.amountIn, context: context, locale: locale),
                assetOut: createAsset(context.receiveAsset, amount: receiveAmount, context: context, locale: locale)
                    .approximated(!isReceiveFinal),
                isReceiveFinal: isReceiveFinal,
                steps: order.map {
                    stepsFactory.createSteps(
                        for: $0,
                        directSwapCreatedAt: context.presentation.directSwapCreatedAt,
                        refundDetails: refund,
                        locale: locale
                    )
                } ?? [],
                connectionMessage: context.presentation.connectionMessage(locale: locale),
                message: createMessage(for: context, locale: locale),
                rate: detailsViewModelFactory.rateViewModel(
                    from: RateParams(
                        assetDisplayInfoIn: context.payAsset.assetDisplayInfo,
                        assetDisplayInfoOut: context.receiveAsset.assetDisplayInfo,
                        amountIn: record.amountIn,
                        amountOut: receiveAmount
                    ),
                    locale: locale
                ),
                route: context.record.routeGroup == .changeNow ? createRoute(for: context) : [],
                fee: context.networkFeeViewModel(using: balanceViewModelFactoryFacade, locale: locale),
                wallet: context.wallet.fetchMetaChainAccount(for: context.payAsset.chain.accountRequest()).flatMap {
                    detailsViewModelFactory.walletViewModel(metaAccountResponse: $0)
                },
                recipient: order.map { createRecipient(for: $0, context: context) },
                exchangeId: context.presentation.exchangeId,
                depositAddress: order?.depositAddress,
                transactionHash: context.depositTxHash?.hash,
                payoutHash: order?.tracked.payoutTxHash,
                refundHash: order?.tracked.refundTxHash
            ),
            action: createAction(for: context)
        )
    }
}

private extension SwapOperationViewModelFactory {
    func createBalance(
        _ amount: Balance,
        chainAsset: ChainAsset,
        context: SwapOperationContext,
        locale: Locale
    ) -> BalanceViewModelProtocol {
        balanceViewModelFactoryFacade.balanceFromPrice(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            amount: amount.decimal(assetInfo: chainAsset.assetDisplayInfo),
            priceData: context.price(for: chainAsset)
        ).value(for: locale)
    }

    func createAmount(from context: SwapOperationContext, locale: Locale) -> BalanceViewModelProtocol {
        if let refunded = context.refundedAmount {
            let balance = createBalance(refunded, chainAsset: context.depositAsset, context: context, locale: locale)
            return BalanceViewModel(amount: "+" + balance.amount, price: balance.price)
        }

        if let received = context.receivedAmount {
            let balance = createBalance(received, chainAsset: context.receiveAsset, context: context, locale: locale)
            return BalanceViewModel(amount: "+" + balance.amount, price: balance.price)
        }

        let balance = createBalance(
            context.record.amountOutEstimate,
            chainAsset: context.receiveAsset,
            context: context,
            locale: locale
        )

        return BalanceViewModel(amount: balance.amount.approximatelyEqual(), price: balance.price)
    }

    func createAsset(
        _ chainAsset: ChainAsset,
        amount: Balance,
        context: SwapOperationContext,
        locale: Locale
    ) -> SwapAssetAmountViewModel {
        detailsViewModelFactory.assetViewModel(
            chainAsset: chainAsset,
            amount: amount,
            priceData: context.price(for: chainAsset),
            locale: locale
        )
    }

    func createRecipient(
        for order: ExchangerOrderRecord,
        context: SwapOperationContext
    ) -> SwapOperationRecipientViewModel {
        SwapOperationRecipientViewModel(
            walletName: context.wallet.name,
            details: [order.payoutAddress.truncated, context.receiveAsset.chain.name].joined(with: .middleDot)
        )
    }

    func createRoute(for context: SwapOperationContext) -> [SwapRouteItemView.ItemViewModel] {
        let legs = context.record.legs
        let chainsOut = legs.map { context.chains[$0.assetOut.chainId] }
        let chainsIn: [ChainModel?] = [context.payAsset.chain] + chainsOut.dropLast()

        let hops = zip(legs, zip(chainsIn, chainsOut)).map { leg, chains in
            SwapRouteHop(chainIn: chains.0, chainOut: chains.1, isExchange: leg.label == .exchange)
        }

        return detailsViewModelFactory.routeViewModel(from: hops)
    }

    func refundDetails(_ context: SwapOperationContext, locale: Locale) -> String? {
        let amount = context.refundedAmount.map {
            createBalance($0, chainAsset: context.depositAsset, context: context, locale: locale).amount
        }

        let details = [amount, context.order?.tracked.refundTxHash?.truncated].compactMap { $0 }

        return details.isEmpty ? nil : details.joined(with: .middleDot)
    }

    func createMessage(for context: SwapOperationContext, locale: Locale) -> String? {
        switch context.status {
        case .failed where context.order?.isDepositProvenAbsent == true:
            return createNotFundedMessage(for: context, locale: locale)
        case .failed where context.order == nil && context.record.legs.count > 1, .resultUnknown:
            return R.string(preferredLanguages: locale.rLanguages).localizable.swapsHistoryMessageUnknown()
        default:
            return context.presentation.message(locale: locale)
        }
    }

    func createNotFundedMessage(for context: SwapOperationContext, locale: Locale) -> String? {
        guard let order = context.order else {
            return nil
        }

        let isMixed = context.record.routeKind == .mixed

        let amount = createBalance(
            order.payAmount.balance(precision: context.depositAsset.asset.precision, rounding: .floor),
            chainAsset: context.depositAsset,
            context: context,
            locale: locale
        ).amount

        return SwapOrderPresentation.depositFailedMessage(
            amount: isMixed ? amount.approximatelyEqual() : amount,
            network: context.depositAsset.chain.name,
            isMixed: isMixed,
            hasTxHash: order.depositTxHash != nil,
            locale: locale
        )
    }

    func createAction(for context: SwapOperationContext) -> SwapOperationViewModel.Action? {
        if context.presentation.offersSupport {
            return .contactSupport
        }

        return [.pending, .statusUnavailable].contains(context.status) ? nil : .repeatOperation
    }
}

extension SwapOperationContext {
    func networkFeeViewModel(
        using factory: BalanceViewModelFactoryFacadeProtocol,
        locale: Locale
    ) -> BalanceViewModelProtocol? {
        let fees = record.networkFeeAmounts
        guard !fees.isEmpty else { return nil }

        let unknown = R.string(preferredLanguages: locale.rLanguages).localizable.commonValueUnknown()
        var total: Decimal = 0

        for (id, amount) in fees {
            guard
                let asset = chains[id.chainId]?.chainAsset(for: id.assetId),
                let value = Decimal.fromSubstrateAmount(amount, precision: asset.assetDisplayInfo.assetPrecision)
            else {
                return BalanceViewModel(amount: unknown, price: nil)
            }

            let priceData = price(for: asset)
            if fees.count == 1 {
                return factory.balanceFromPrice(
                    targetAssetInfo: asset.assetDisplayInfo,
                    amount: value,
                    priceData: priceData
                ).value(for: locale)
            }

            guard let rate = priceData?.decimalRate, rate > 0 else {
                return BalanceViewModel(amount: unknown, price: nil)
            }

            total += value * rate
        }

        let fiat = factory.priceFromFiatAmount(total, currencyId: prices?.currencyId).value(for: locale)
        return BalanceViewModel(amount: fiat, price: nil)
    }
}
