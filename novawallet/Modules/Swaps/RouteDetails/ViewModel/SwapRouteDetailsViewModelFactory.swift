import Foundation
import Foundation_iOS

protocol SwapRouteDetailsViewModelFactoryProtocol {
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
        amount: Balance,
        isEstimate: Bool = false,
        locale: Locale
    ) -> AssetAmountRouteItemView.ViewModel {
        let assetDisplayInfo = chainAsset.assetDisplayInfo

        let imageViewModel = assetIconViewModelFactory.createAssetIconViewModel(
            from: assetDisplayInfo
        )

        let amount = balanceViewModelFacade.amountFromValue(
            targetAssetInfo: assetDisplayInfo,
            value: amount.decimal(assetInfo: assetDisplayInfo)
        ).value(for: locale)

        return AssetAmountRouteItemView.ViewModel(
            imageViewModel: imageViewModel,
            amount: isEstimate ? amount.approximatelyEqual() : amount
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
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let provider = ExchangerProviderInfo.name
        let operation = params.operation
        let netAmountIn = params.netAmountIn
        let netAmountOut = params.netAmountOut

        let amountIn = createAmountItem(from: operation.assetIn, amount: netAmountIn, locale: locale)
        let amountOut = createAmountItem(
            from: operation.assetOut,
            amount: netAmountOut,
            isEstimate: true,
            locale: locale
        )

        let recipientDetails = recipient.map {
            strings.swapsExchangerRouteRecipient(
                $0.truncated(prefix: Constants.recipientPrefix, suffix: Constants.recipientSuffix)
            )
        }

        return [
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelTransfer(),
                amountItems: [amountIn],
                fee: createFee(from: params.fee, chain: operation.assetIn.chain, locale: locale),
                networkItems: [operation.assetIn.chain.name, provider]
            ),
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelSwap(),
                amountItems: [amountIn, amountOut],
                fee: SwapBaseViewModelFactory.rateViewModel(
                    from: RateParams(
                        assetDisplayInfoIn: operation.assetIn.assetDisplayInfo,
                        assetDisplayInfoOut: operation.assetOut.assetDisplayInfo,
                        amountIn: netAmountIn,
                        amountOut: netAmountOut
                    ),
                    facade: balanceViewModelFacade,
                    locale: locale
                ),
                networkItems: [provider]
            ),
            SwapRouteDetailsItemContent.ViewModel(
                type: strings.swapsLabelTransfer(),
                amountItems: [amountOut],
                fee: recipientDetails ?? "",
                networkItems: [provider, operation.assetOut.chain.name]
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
