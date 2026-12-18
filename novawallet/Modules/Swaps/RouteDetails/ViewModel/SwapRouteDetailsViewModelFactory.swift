import Foundation
import Foundation_iOS

protocol SwapRouteDetailsViewModelFactoryProtocol {
    func createHistoryViewModel(from context: SwapOperationContext, locale: Locale) -> SwapRouteDetailsViewModel

    func createViewModel(
        for operation: AssetExchangeMetaOperationProtocol,
        fee: AssetExchangeOperationFee?,
        netAmountIn: Balance,
        netAmountOut: Balance,
        locale: Locale
    ) -> SwapRouteDetailsItemContent.ViewModel

    func createExchangerViewModels(
        for params: SwapRouteDetailsOperationParams,
        recipient: AccountAddress?,
        locale: Locale
    ) -> [SwapRouteDetailsItemContent.ViewModel]
}

struct SwapRouteDetailsOperationParams {
    let operation: AssetExchangeMetaOperationProtocol
    let fee: AssetExchangeOperationFee?
    let netAmountIn: Balance
    let netAmountOut: Balance
}

final class SwapRouteDetailsViewModelFactory {
    let assetIconViewModelFactory: AssetIconViewModelFactoryProtocol
    let balanceViewModelFacade: BalanceViewModelFactoryFacadeProtocol
    let priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    let priceStore: AssetExchangePriceStoring
    let percentFormatter: LocalizableResource<NumberFormatter>

    init(
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol,
        assetIconViewModelFactory: AssetIconViewModelFactoryProtocol = AssetIconViewModelFactory(),
        priceStore: AssetExchangePriceStoring,
        percentFormatter: LocalizableResource<NumberFormatter>
    ) {
        self.priceAssetInfoFactory = priceAssetInfoFactory
        balanceViewModelFacade = BalanceViewModelFactoryFacade(priceAssetInfoFactory: priceAssetInfoFactory)
        self.assetIconViewModelFactory = assetIconViewModelFactory
        self.priceStore = priceStore
        self.percentFormatter = percentFormatter
    }
}

private extension SwapRouteDetailsViewModelFactory {
    func createType(
        from operation: AssetExchangeMetaOperationProtocol,
        locale: Locale
    ) -> String {
        switch operation.label {
        case .swap:
            R.string(preferredLanguages: locale.rLanguages).localizable.swapsLabelSwap()
        case .transfer:
            R.string(preferredLanguages: locale.rLanguages).localizable.swapsLabelTransfer()
        case .exchange:
            ""
        }
    }

    func createAmountItem(
        from chainAsset: ChainAsset,
        amount: Balance?,
        isEstimate: Bool = false,
        locale: Locale
    ) -> AssetAmountRouteItemView.ViewModel {
        let assetDisplayInfo = chainAsset.assetDisplayInfo

        let imageViewModel = assetIconViewModelFactory.createAssetIconViewModel(
            from: assetDisplayInfo
        )

        guard let amount else {
            return .init(imageViewModel: imageViewModel, amount: chainAsset.asset.symbol)
        }

        let formatted = balanceViewModelFacade.amountFromValue(
            targetAssetInfo: assetDisplayInfo,
            value: amount.decimal(assetInfo: assetDisplayInfo)
        ).value(for: locale)

        return AssetAmountRouteItemView.ViewModel(
            imageViewModel: imageViewModel,
            amount: isEstimate ? formatted.approximatelyEqual() : formatted
        )
    }

    func createAmountItems(
        from operation: AssetExchangeMetaOperationProtocol,
        netAmountIn: Balance,
        netAmountOut: Balance,
        locale: Locale
    ) -> [AssetAmountRouteItemView.ViewModel] {
        switch operation.label {
        case .swap:
            [
                createAmountItem(
                    from: operation.assetIn,
                    amount: netAmountIn,
                    locale: locale
                ),
                createAmountItem(
                    from: operation.assetOut,
                    amount: netAmountOut,
                    locale: locale
                )
            ]
        case .transfer:
            [
                createAmountItem(
                    from: operation.assetOut,
                    amount: netAmountOut,
                    locale: locale
                )
            ]
        case .exchange:
            []
        }
    }

    func createNetworkItems(from operation: AssetExchangeMetaOperationProtocol) -> [LabelRouteItemView.ViewModel] {
        switch operation.label {
        case .swap:
            [
                operation.assetIn.chain.name
            ]
        case .transfer:
            [
                operation.assetIn.chain.name,
                operation.assetOut.chain.name
            ]
        case .exchange:
            []
        }
    }

    func createFee(
        from fee: AssetExchangeOperationFee?,
        chain: ChainModel,
        locale: Locale
    ) -> String {
        guard let fee else {
            return ""
        }

        let totalAmountInFiat = fee.totalInFiat(in: chain, priceStore: priceStore)

        let amount = balanceViewModelFacade.priceFromFiatAmount(
            totalAmountInFiat,
            currencyId: priceStore.getCurrencyId()
        ).value(for: locale)

        return R.string(preferredLanguages: locale.rLanguages).localizable.commonFeeAmountPrefixed(amount)
    }
}

extension SwapRouteDetailsViewModelFactory: SwapRouteDetailsViewModelFactoryProtocol {
    func createViewModel(
        for operation: AssetExchangeMetaOperationProtocol,
        fee: AssetExchangeOperationFee?,
        netAmountIn: Balance,
        netAmountOut: Balance,
        locale: Locale
    ) -> SwapRouteDetailsItemContent.ViewModel {
        let fee = createFee(
            from: fee,
            chain: operation.assetIn.chain,
            locale: locale
        )

        return SwapRouteDetailsItemContent.ViewModel(
            type: createType(from: operation, locale: locale),
            amountItems: createAmountItems(
                from: operation,
                netAmountIn: netAmountIn,
                netAmountOut: netAmountOut,
                locale: locale
            ),
            fee: fee,
            networkItems: createNetworkItems(from: operation)
        )
    }

    func createExchangerViewModels(
        for params: SwapRouteDetailsOperationParams,
        recipient: AccountAddress?,
        locale: Locale
    ) -> [SwapRouteDetailsItemContent.ViewModel] {
        let exchange = Exchange(
            assetIn: params.operation.assetIn,
            assetOut: params.operation.assetOut,
            amountIn: params.netAmountIn,
            amountOut: params.netAmountOut,
            isEstimate: true,
            fee: createFee(from: params.fee, chain: params.operation.assetIn.chain, locale: locale),
            recipient: recipient
        )

        return exchangeRows(exchange, locale: locale)
    }

    func createHistoryViewModel(from context: SwapOperationContext, locale: Locale) -> SwapRouteDetailsViewModel {
        let record = context.record
        let legs = record.legs
        let assets = [context.payAsset] + legs.map {
            context.chains[$0.assetOut.chainId]?.chainAsset(for: $0.assetOut.assetId)
        }

        return legs.enumerated().flatMap { index, leg -> SwapRouteDetailsViewModel in
            guard let input = assets[index], let output = assets[index + 1] else {
                return partialHistoryLeg(at: index, assets: assets, context: context, locale: locale)
            }

            let amountIn = historyAmount(at: index, context: context)
            let amountOut = historyAmount(at: index + 1, context: context)

            if leg.label == .exchange {
                let exchange = Exchange(
                    assetIn: input,
                    assetOut: output,
                    amountIn: amountIn,
                    amountOut: amountOut,
                    isEstimate: context.receivedAmount == nil,
                    fee: historyFee(context, locale: locale),
                    recipient: context.order?.payoutAddress
                )

                return exchangeRows(exchange, locale: locale)
            }

            let strings = R.string(preferredLanguages: locale.rLanguages).localizable
            let pay = createAmountItem(from: input, amount: amountIn, locale: locale)
            let receive = createAmountItem(from: output, amount: amountOut, locale: locale)
            let isSwap = leg.label == .swap

            return [.init(
                type: isSwap ? strings.swapsLabelSwap() : strings.swapsLabelTransfer(),
                amountItems: isSwap ? [pay, receive] : [amountOut != nil ? receive : pay],
                fee: "",
                networkItems: isSwap ? [input.chain.name] : [input.chain.name, output.chain.name]
            )]
        }
    }
}

private extension SwapRouteDetailsViewModelFactory {
    struct Exchange {
        let assetIn: ChainAsset
        let assetOut: ChainAsset
        let amountIn: Balance?
        let amountOut: Balance?
        let isEstimate: Bool
        let fee: String
        let recipient: AccountAddress?
    }

    func partialHistoryLeg(
        at index: Int,
        assets: [ChainAsset?],
        context: SwapOperationContext,
        locale: Locale
    ) -> SwapRouteDetailsViewModel {
        let isInput = assets[index] != nil
        let position = isInput ? index : index + 1
        guard let asset = assets[position] else { return [] }

        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let leg = context.record.legs[index]
        let item = createAmountItem(
            from: asset,
            amount: historyAmount(at: position, context: context),
            isEstimate: position == context.record.legs.count && context.receivedAmount == nil,
            locale: locale
        )
        let provider = ExchangerProviderInfo.name
        let transfer = isInput ? [asset.chain.name, provider] : [provider, asset.chain.name]
        let isPayout = leg.label == .exchange && !isInput

        return [.init(
            type: leg.label == .swap ? strings.swapsLabelSwap() : strings.swapsLabelTransfer(),
            amountItems: [item],
            fee: isPayout ? recipientDetails(context.order?.payoutAddress, locale: locale) : "",
            networkItems: leg.label == .exchange ? transfer : [asset.chain.name]
        )]
    }

    func historyAmount(at index: Int, context: SwapOperationContext) -> Balance? {
        let record = context.record
        if index == 0 {
            return record.amountIn
        } else if index == record.legs.count {
            return context.receivedAmount ?? record.amountOutEstimate
        } else if record.legs[index].label == .exchange {
            return context.order?.payAmount.balance(precision: context.depositAsset.asset.precision, rounding: .floor)
        }

        return nil
    }

    func historyFee(_ context: SwapOperationContext, locale: Locale) -> String {
        guard
            context.record.legs.count == 1,
            let fee = context.record.networkFee,
            let feeAsset = context.feeAsset else {
            return ""
        }

        let amount = balanceViewModelFacade.balanceFromPrice(
            targetAssetInfo: feeAsset.assetDisplayInfo,
            amount: fee.decimal(assetInfo: feeAsset.assetDisplayInfo),
            priceData: context.price(for: feeAsset)
        ).value(for: locale)

        return R.string(preferredLanguages: locale.rLanguages).localizable.commonFeeAmountPrefixed(
            amount.price ?? amount.amount
        )
    }

    func rate(for exchange: Exchange, locale: Locale) -> String {
        guard let amountIn = exchange.amountIn, let amountOut = exchange.amountOut else {
            return ""
        }

        return SwapBaseViewModelFactory.rateViewModel(
            from: RateParams(
                assetDisplayInfoIn: exchange.assetIn.assetDisplayInfo,
                assetDisplayInfoOut: exchange.assetOut.assetDisplayInfo,
                amountIn: amountIn,
                amountOut: amountOut
            ),
            facade: balanceViewModelFacade,
            locale: locale
        )
    }

    func recipientDetails(_ recipient: AccountAddress?, locale: Locale) -> String {
        guard let recipient else { return "" }

        return R.string(preferredLanguages: locale.rLanguages).localizable.swapsExchangerRouteRecipient(
            recipient.truncated(prefix: Constants.recipientPrefix, suffix: Constants.recipientSuffix)
        )
    }

    func exchangeRows(_ exchange: Exchange, locale: Locale) -> SwapRouteDetailsViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let provider = ExchangerProviderInfo.name
        let amountIn = createAmountItem(from: exchange.assetIn, amount: exchange.amountIn, locale: locale)
        let amountOut = createAmountItem(
            from: exchange.assetOut,
            amount: exchange.amountOut,
            isEstimate: exchange.isEstimate,
            locale: locale
        )

        return [
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelTransfer(),
                amountItems: [amountIn],
                fee: exchange.fee,
                networkItems: [exchange.assetIn.chain.name, provider]
            ),
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelSwap(),
                amountItems: [amountIn, amountOut],
                fee: rate(for: exchange, locale: locale),
                networkItems: [provider]
            ),
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelTransfer(),
                amountItems: [amountOut],
                fee: recipientDetails(exchange.recipient, locale: locale),
                networkItems: [provider, exchange.assetOut.chain.name]
            )
        ]
    }
}

private extension SwapRouteDetailsViewModelFactory {
    enum Constants {
        static let recipientPrefix = 6
        static let recipientSuffix = 4
    }
}
