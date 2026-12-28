import Foundation
import BigInt
import Foundation_iOS

struct SwapRouteHop {
    let chainIn: ChainModel?
    let chainOut: ChainModel?
    let isExchange: Bool
}

struct RateParams {
    let assetDisplayInfoIn: AssetBalanceDisplayInfo
    let assetDisplayInfoOut: AssetBalanceDisplayInfo
    let amountIn: BigUInt
    let amountOut: BigUInt
}

protocol SwapBaseViewModelFactoryProtocol {
    func rateViewModel(from params: RateParams, locale: Locale) -> String

    func routeViewModel(from metaOperations: [AssetExchangeMetaOperationProtocol]) -> [SwapRouteItemView.ViewModel]

    func routeViewModel(from hops: [SwapRouteHop]) -> [SwapRouteItemView.ViewModel]

    func executionTimeViewModel(from timeInterval: TimeInterval, locale: Locale) -> String

    func exchangerExecutionTimeViewModel(from durationMinutes: ClosedRange<Int>, locale: Locale) -> String

    func commissionDisclosureViewModel(rate: BigRational, locale: Locale) -> String

    func priceDifferenceViewModel(
        rateParams: RateParams,
        priceIn: PriceData?,
        priceOut: PriceData?,
        locale: Locale
    ) -> DifferenceViewModel?

    func feeViewModel(
        total: AssetExchangeFee.Total,
        locale: Locale
    ) -> NetworkFeeInfoViewModel

    func exchangerLimitText(for error: ExchangerQuoteError, payChainAsset: ChainAsset, locale: Locale) -> String?
}

class SwapBaseViewModelFactory {
    let balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol
    let priceDifferenceModelFactory: SwapPriceDifferenceModelFactoryProtocol
    let percentFormatter: LocalizableResource<NumberFormatter>
    let priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    let quantityFormatter = NumberFormatter.quantity.localizableResource()

    init(
        balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol,
        priceDifferenceModelFactory: SwapPriceDifferenceModelFactoryProtocol,
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol,
        percentFormatter: LocalizableResource<NumberFormatter>
    ) {
        self.balanceViewModelFactoryFacade = balanceViewModelFactoryFacade
        self.priceDifferenceModelFactory = priceDifferenceModelFactory
        self.priceAssetInfoFactory = priceAssetInfoFactory
        self.percentFormatter = percentFormatter
    }

    func formatPriceDifference(amount: Decimal, locale: Locale) -> String {
        percentFormatter.value(for: locale).stringFromDecimal(amount) ?? ""
    }

    static func commissionPercent(
        rate: BigRational,
        percentFormatter: LocalizableResource<NumberFormatter>,
        locale: Locale
    ) -> String {
        rate.decimalValue.map {
            percentFormatter.value(for: locale).stringFromDecimal($0) ?? ""
        } ?? ""
    }

    static func commissionDisclosure(
        rate: BigRational,
        percentFormatter: LocalizableResource<NumberFormatter>,
        locale: Locale
    ) -> String {
        let percent = commissionPercent(rate: rate, percentFormatter: percentFormatter, locale: locale)

        return R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.swapsCommissionDisclosure(percent)
    }
}

extension SwapBaseViewModelFactory: SwapBaseViewModelFactoryProtocol {
    func exchangerLimitText(for error: ExchangerQuoteError, payChainAsset: ChainAsset, locale: Locale) -> String? {
        balanceViewModelFactoryFacade.exchangerLimitText(
            for: error,
            payChainAssetId: payChainAsset.chainAssetId,
            locale: locale
        )
    }

    func rateViewModel(from params: RateParams, locale: Locale) -> String {
        Self.rateViewModel(from: params, facade: balanceViewModelFactoryFacade, locale: locale)
    }

    static func rateViewModel(
        from params: RateParams,
        facade: BalanceViewModelFactoryFacadeProtocol,
        locale: Locale
    ) -> String {
        guard
            let rate = Decimal.rateFromSubstrate(
                amount1: params.amountIn,
                amount2: params.amountOut,
                precision1: params.assetDisplayInfoIn.assetPrecision,
                precision2: params.assetDisplayInfoOut.assetPrecision
            ) else {
            return ""
        }

        let amountIn = facade.amountFromValue(
            targetAssetInfo: params.assetDisplayInfoIn,
            value: 1
        ).value(for: locale)
        let amountOut = facade.amountFromValue(
            targetAssetInfo: params.assetDisplayInfoOut,
            value: rate
        ).value(for: locale)

        return amountIn.estimatedEqual(to: amountOut)
    }

    func priceDifferenceViewModel(
        rateParams params: RateParams,
        priceIn: PriceData?,
        priceOut: PriceData?,
        locale: Locale
    ) -> DifferenceViewModel? {
        guard
            let model = priceDifferenceModelFactory.createModel(
                params: params,
                priceIn: priceIn,
                priceOut: priceOut
            ) else {
            return nil
        }

        let diffString = formatPriceDifference(amount: model.diff, locale: locale)

        return DifferenceViewModel(details: diffString, attention: model.attention)
    }

    func routeViewModel(from metaOperations: [AssetExchangeMetaOperationProtocol]) -> [SwapRouteItemView.ViewModel] {
        routeViewModel(from: metaOperations.map {
            SwapRouteHop(chainIn: $0.assetIn.chain, chainOut: $0.assetOut.chain, isExchange: $0.label == .exchange)
        })
    }

    func routeViewModel(from hops: [SwapRouteHop]) -> [SwapRouteItemView.ViewModel] {
        var items: [SwapRouteItemView.ViewModel] = []
        var lastChainId: ChainModel.Id?

        let appendChain: (ChainModel?) -> Void = { chain in
            guard let chain, lastChainId != chain.chainId else {
                return
            }

            lastChainId = chain.chainId
            items.append(
                SwapRouteItemView.ItemViewModel(
                    title: nil,
                    icon: ImageViewModelFactory.createChainIconOrDefault(from: chain.icon)
                )
            )
        }

        for hop in hops {
            appendChain(hop.chainIn)

            if hop.isExchange {
                items.append(
                    SwapRouteItemView.ItemViewModel(
                        title: nil,
                        icon: R.image.iconChangeNow().map { StaticImageViewModel(image: $0) }
                    )
                )
                lastChainId = nil
            }

            appendChain(hop.chainOut)
        }

        return items
    }

    func executionTimeViewModel(from timeInterval: TimeInterval, locale: Locale) -> String {
        R.string(preferredLanguages: locale.rLanguages).localizable.commonSecondsFormat(
            format: Int(timeInterval.rounded(.up))
        ).approximately()
    }

    func exchangerExecutionTimeViewModel(from durationMinutes: ClosedRange<Int>, locale: Locale) -> String {
        let formatter = quantityFormatter.value(for: locale)

        let lowerBound = formatter.string(from: NSNumber(value: durationMinutes.lowerBound)) ?? ""
        let upperBound = formatter.string(from: NSNumber(value: durationMinutes.upperBound)) ?? ""

        return R.string(preferredLanguages: locale.rLanguages).localizable.swapsExchangerExecTimeRange(
            lowerBound,
            upperBound
        )
    }

    func commissionDisclosureViewModel(rate: BigRational, locale: Locale) -> String {
        Self.commissionDisclosure(rate: rate, percentFormatter: percentFormatter, locale: locale)
    }

    func feeViewModel(
        total: AssetExchangeFee.Total,
        locale: Locale
    ) -> NetworkFeeInfoViewModel {
        let amount = total.formatted(using: balanceViewModelFactoryFacade, locale: locale)

        return .init(
            isEditable: false,
            balanceViewModel: BalanceViewModel(amount: amount, price: nil)
        )
    }
}

extension AssetExchangeFee.Total {
    func formatted(using facade: BalanceViewModelFactoryFacadeProtocol, locale: Locale) -> String {
        switch self {
        case let .fiat(value, currencyId):
            facade.priceFromFiatAmount(value, currencyId: currencyId).value(for: locale)
        case let .token(value, asset):
            facade.amountFromValue(targetAssetInfo: asset, value: value).value(for: locale)
        case .unavailable:
            R.string(preferredLanguages: locale.rLanguages).localizable.commonValueUnknown()
        }
    }
}
