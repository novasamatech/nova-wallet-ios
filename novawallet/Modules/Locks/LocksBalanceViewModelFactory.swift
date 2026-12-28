import BigInt
import Foundation

protocol LocksBalanceViewModelFactoryProtocol {
    func formatBalance(input: LocksViewInput, locale: Locale) -> FormattedBalance

    func formatPlankValue(
        plank: BigUInt,
        chainAssetId: ChainAssetId,
        chains: [ChainModel.Id: ChainModel],
        prices: [ChainAssetId: PriceData],
        locale: Locale
    ) -> FormattedPlank?
}

struct FormattedBalance {
    let total: String
    let transferrable: String
    let locks: String

    let percentageBase: Decimal?
    let transferrablePrice: Decimal?
    let locksPrice: Decimal?
}

struct FormattedPlank {
    let amount: String
    let price: String?
    let priceValue: Decimal
}

final class LocksBalanceViewModelFactory: LocksBalanceViewModelFactoryProtocol {
    let priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    let assetFormatterFactory: AssetBalanceFormatterFactoryProtocol
    let currencyManager: CurrencyManagerProtocol

    init(
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol,
        assetFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.priceAssetInfoFactory = priceAssetInfoFactory
        self.assetFormatterFactory = assetFormatterFactory
        self.currencyManager = currencyManager
    }

    func formatBalance(input: LocksViewInput, locale: Locale) -> FormattedBalance {
        let chains = input.chains
        let prices = input.prices
        let external: [AssetListAssetAccountInfo] = input.externalBalances.compactMap { id, items in
            guard let asset = chains[id.chainId]?.asset(for: id.assetId) else { return nil }

            return .init(asset: asset, balance: items.reduce(0) { $0 + $1.amount }, priceData: prices[id])
        }

        func holdings(_ keyPath: KeyPath<AssetBalance, Balance>) -> [AssetListAssetAccountInfo] {
            input.balances.compactMap { balance in
                let id = balance.chainAssetId
                guard let asset = chains[id.chainId]?.asset(for: id.assetId) else { return nil }

                return .init(asset: asset, balance: balance[keyPath: keyPath], priceData: prices[id])
            }
        }

        let priceData = prices.values.first(where: \.hasPositiveRate)
        let allHoldings = holdings(\.totalInPlank) + external
        let fullyPriced = allHoldings.allSatisfy { $0.balance == 0 || $0.priceData?.hasPositiveRate == true }

        func total(_ items: [AssetListAssetAccountInfo]) -> Decimal? {
            let value = AssetListAssetAccountInfo.total(from: items)
            return !input.hasAllBalances && value == 0 ? nil : value
        }

        let totalPrice = total(allHoldings)
        let transferrablePrice = total(holdings(\.transferable))
        let locksPrice = total(holdings(\.locked) + external)

        return .init(
            total: formatPrice(amount: totalPrice, priceData: priceData, locale: locale),
            transferrable: formatPrice(amount: transferrablePrice, priceData: priceData, locale: locale),
            locks: formatPrice(amount: locksPrice, priceData: priceData, locale: locale),
            percentageBase: input.hasAllBalances && fullyPriced ? totalPrice : nil,
            transferrablePrice: transferrablePrice,
            locksPrice: locksPrice
        )
    }

    func formatPlankValue(
        plank: BigUInt,
        chainAssetId: ChainAssetId,
        chains: [ChainModel.Id: ChainModel],
        prices: [ChainAssetId: PriceData],
        locale: Locale
    ) -> FormattedPlank? {
        guard let chain = chains[chainAssetId.chainId], let asset = chain.asset(for: chainAssetId.assetId) else {
            return nil
        }

        let amount = Decimal.fromSubstrateAmount(plank, precision: asset.displayInfo.assetPrecision) ?? 0
        let formattedAmount = formatAmount(
            amount,
            assetDisplayInfo: ChainAsset(chain: chain, asset: asset).assetDisplayInfo,
            locale: locale
        )

        guard let priceData = prices[chainAssetId], let rate = priceData.decimalRate, rate > 0 else {
            return .init(amount: formattedAmount, price: nil, priceValue: 0)
        }

        let price = amount * rate
        return .init(
            amount: formattedAmount,
            price: formatPrice(amount: price, priceData: priceData, locale: locale),
            priceValue: price
        )
    }

    private func formatPrice(amount: Decimal?, priceData: PriceData?, locale: Locale) -> String {
        guard let amount else {
            return R.string(preferredLanguages: locale.rLanguages).localizable.commonValueUnknown()
        }

        let currencyId = priceData?.currencyId ?? currencyManager.selectedCurrency.id
        let assetDisplayInfo = priceAssetInfoFactory.createAssetBalanceDisplayInfo(from: currencyId)
        let priceFormatter = assetFormatterFactory.createAssetPriceFormatter(for: assetDisplayInfo)
        return priceFormatter.value(for: locale).stringFromDecimal(amount) ?? ""
    }

    private func formatAmount(
        _ amount: Decimal,
        assetDisplayInfo: AssetBalanceDisplayInfo,
        locale: Locale
    ) -> String {
        let priceFormatter = assetFormatterFactory.createTokenFormatter(for: assetDisplayInfo)
        return priceFormatter.value(for: locale).stringFromDecimal(amount) ?? ""
    }
}
