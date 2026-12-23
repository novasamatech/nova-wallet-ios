import Foundation
import Foundation_iOS
import BigInt
import Operation_iOS

struct AssetListAssetAccountInfo {
    let asset: AssetModel
    let balance: BigUInt?
    let priceData: PriceData?

    var assetId: AssetModel.Id { asset.assetId }
    var assetInfo: AssetBalanceDisplayInfo { asset.displayInfo }

    static func total(from items: [AssetListAssetAccountInfo]) -> Decimal? {
        var total: Decimal = 0

        for item in items where item.asset.hasPrice || item.priceData != nil {
            guard let balance = item.balance else { return nil }
            guard balance > 0 else { continue }

            guard
                let price = item.priceData?.decimalRate, price > 0,
                let amount = Decimal.fromSubstrateAmount(balance, precision: item.assetInfo.assetPrecision)
            else {
                return nil
            }

            total += amount * price
        }

        return total > 0 || !items.contains(where: { ($0.balance ?? 0) > 0 }) ? total : nil
    }
}

struct AssetListNetworkGroupViewModelParams {
    let chain: ChainModel
    let assets: [AssetListAssetAccountInfo]
    let connected: Bool
}

struct AssetListTokenGroupViewModelParams {
    let assetsList: [AssetListAssetModel]
    let group: AssetListAssetGroupModel
    let maybePrices: [ChainAssetId: PriceData]?
    let connected: Bool
}

struct AssetListTokenGroupAssetViewModelParams {
    let assetModel: AssetListAssetModel
    let maybePrices: [ChainAssetId: PriceData]?
    let connected: Bool
}

struct AssetListNetworkGroupAssetViewModelParams {
    let chainId: ChainModel.Id
    let assetAccountInfo: AssetListAssetAccountInfo
    let connected: Bool
}

protocol AssetListAssetViewModelFactoryProtocol {
    func createNetworkGroupViewModel(
        params: AssetListNetworkGroupViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListNetworkGroupViewModel

    func createTokenGroupViewModel(
        params: AssetListTokenGroupViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListTokenGroupViewModel?

    func createTokenGroupAssetViewModel(
        params: AssetListTokenGroupAssetViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListTokenGroupAssetViewModel?

    func createNetworkGroupAssetViewModel(
        params: AssetListNetworkGroupAssetViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListNetworkGroupAssetViewModel
}

class AssetListAssetViewModelFactory {
    let chainAssetViewModelFactory: ChainAssetViewModelFactoryProtocol
    let priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    let assetFormatterFactory: AssetBalanceFormatterFactoryProtocol
    let percentFormatter: LocalizableResource<NumberFormatter>
    let assetIconViewModelFactory: AssetIconViewModelFactoryProtocol
    let currencyManager: CurrencyManagerProtocol

    lazy var formattingCache = AssetFormattingCache(factory: assetFormatterFactory)

    private(set) lazy var cssColorFactory = CSSGradientFactory()

    func formatPrice(
        from prices: [AssetListAssetAccountInfo],
        currencyId: Int?,
        useSuffixForBigNumbers: Bool = true,
        locale: Locale
    ) -> String {
        guard let total = AssetListAssetAccountInfo.total(from: prices) else {
            return R.string(preferredLanguages: locale.rLanguages).localizable.commonValueUnknown()
        }

        let assetDisplayInfo = priceAssetInfoFactory.createAssetBalanceDisplayInfo(
            from: currencyId ?? currencyManager.selectedCurrency.id
        )

        return formattingCache.formatPrice(
            total,
            info: assetDisplayInfo,
            useSuffixForBigNumbers: useSuffixForBigNumbers,
            locale: locale
        )
    }

    init(
        chainAssetViewModelFactory: ChainAssetViewModelFactoryProtocol,
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol,
        assetFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        percentFormatter: LocalizableResource<NumberFormatter>,
        assetIconViewModelFactory: AssetIconViewModelFactoryProtocol,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.chainAssetViewModelFactory = chainAssetViewModelFactory
        self.priceAssetInfoFactory = priceAssetInfoFactory
        self.assetFormatterFactory = assetFormatterFactory
        self.percentFormatter = percentFormatter
        self.assetIconViewModelFactory = assetIconViewModelFactory
        self.currencyManager = currencyManager
    }
}

// MARK: - Private

private extension AssetListAssetViewModelFactory {
    func createBalanceViewModel(
        using assetAccountInfo: AssetListAssetAccountInfo,
        connected: Bool,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListAssetBalanceViewModel {
        let priceState = createPriceState(priceData: assetAccountInfo.priceData, locale: genericParams.locale)

        let (balanceState, balanceValueState) = createBalanceState(
            assetAccountInfo: assetAccountInfo,
            genericParams: genericParams,
            connected: connected
        )

        return AssetListAssetBalanceViewModel(
            price: priceState,
            balanceAmount: balanceState,
            balanceValue: balanceValueState
        )
    }

    func createBalanceViewModel(
        for params: AssetListTokenGroupViewModelParams,
        assetInfo: AssetBalanceDisplayInfo,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListAssetBalanceViewModel {
        let items = params.assetsList.map {
            AssetListPresenterHelpers.createAssetAccountInfo(
                from: $0,
                chain: $0.chainAssetModel.chain,
                maybePrices: params.maybePrices
            )
        }
        let priceData = items.compactMap(\.priceData).first
        let priceState = createPriceState(priceData: priceData, locale: genericParams.locale)

        let amount = formattingCache.formatDecimalAmount(
            params.group.amount,
            info: assetInfo,
            locale: genericParams.locale
        )
        let value = formatPrice(from: items, currencyId: priceData?.currencyId, locale: genericParams.locale)

        return AssetListAssetBalanceViewModel(
            price: priceState,
            balanceAmount: .loaded(value: .wrapped(amount, with: genericParams.privacyModeEnabled)),
            balanceValue: .loaded(value: .wrapped(value, with: genericParams.privacyModeEnabled))
        )
    }

    func createBalanceState(
        assetAccountInfo: AssetListAssetAccountInfo,
        genericParams: ViewModelFactoryGenericParams,
        connected: Bool
    ) -> (
        LoadableViewModelState<SecuredViewModel<String>>,
        LoadableViewModelState<SecuredViewModel<String>>
    ) {
        if let balance = assetAccountInfo.balance {
            let assetInfo = assetAccountInfo.assetInfo
            let balanceViewModelFactory = balanceViewModelFactory(assetInfo: assetInfo)

            let decimalBalance = Decimal.fromSubstrateAmount(
                balance,
                precision: assetInfo.assetPrecision
            ) ?? 0.0

            let balanceAmountString = formattingCache.formatDecimalAmount(
                decimalBalance,
                info: assetInfo,
                locale: genericParams.locale
            )

            let loadedAmount: LoadableViewModelState<SecuredViewModel<String>> = connected
                ? .loaded(value: .wrapped(balanceAmountString, with: genericParams.privacyModeEnabled))
                : .cached(value: .wrapped(balanceAmountString, with: genericParams.privacyModeEnabled))

            if let priceData = assetAccountInfo.priceData {
                let balanceValue = balanceViewModelFactory.priceFromAmount(
                    decimalBalance,
                    priceData: priceData
                ).value(for: genericParams.locale)
                return (loadedAmount, .loaded(value: .wrapped(balanceValue, with: genericParams.privacyModeEnabled)))
            } else {
                return (loadedAmount, .loading)
            }

        } else {
            return (.loading, .loading)
        }
    }

    func balanceViewModelFactory(assetInfo: AssetBalanceDisplayInfo) -> BalanceViewModelFactoryProtocol {
        BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            priceAssetInfoFactory: priceAssetInfoFactory,
            formattingCache: formattingCache
        )
    }

    func createPriceState(
        priceData: PriceData?,
        locale: Locale
    ) -> LoadableViewModelState<AssetPriceViewModel> {
        if
            let priceData,
            let price = Decimal(string: priceData.price) {
            let priceChangeValue = (priceData.dayChange ?? 0.0) / 100.0
            let priceChangeString = percentFormatter.value(for: locale)
                .stringFromDecimal(priceChangeValue) ?? ""
            let priceAssetInfo = priceAssetInfoFactory.createAssetBalanceDisplayInfo(from: priceData.currencyId)

            let priceString = formattingCache.formatPrice(
                price,
                info: priceAssetInfo,
                locale: locale
            )

            let priceChange: ValueDirection<String> = priceChangeValue >= 0.0
                ? .increase(value: priceChangeString) : .decrease(value: priceChangeString)
            return .loaded(value: AssetPriceViewModel(amount: priceString, change: priceChange))
        } else {
            return .loading
        }
    }
}

// MARK: - AssetListAssetViewModelFactoryProtocol

extension AssetListAssetViewModelFactory: AssetListAssetViewModelFactoryProtocol {
    func createNetworkGroupViewModel(
        params: AssetListNetworkGroupViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListNetworkGroupViewModel {
        let assetViewModels = params.assets.map { asset in
            createNetworkGroupAssetViewModel(
                params: .init(
                    chainId: params.chain.chainId,
                    assetAccountInfo: asset,
                    connected: params.connected
                ),
                genericParams: genericParams
            )
        }

        let networkName = params.chain.name.uppercased()

        let iconViewModel = ImageViewModelFactory.createChainIconOrDefault(from: params.chain.icon)

        let currencyId = params.assets.compactMap { $0.priceData?.currencyId }.first
        let priceString = params.assets.isEmpty
            ? R.string(preferredLanguages: genericParams.locale.rLanguages).localizable.commonValueUnknown()
            : formatPrice(from: params.assets, currencyId: currencyId, locale: genericParams.locale)

        return AssetListNetworkGroupViewModel(
            networkName: networkName,
            amount: .wrapped(
                .loaded(value: priceString),
                with: genericParams.privacyModeEnabled
            ),
            icon: iconViewModel,
            assets: assetViewModels
        )
    }

    func createTokenGroupViewModel(
        params: AssetListTokenGroupViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListTokenGroupViewModel? {
        guard let assetInfo = params.assetsList.first?.chainAssetModel.assetDisplayInfo else {
            return nil
        }

        let assetViewModels = params.assetsList.compactMap { assetModel in
            createTokenGroupAssetViewModel(
                params: .init(
                    assetModel: assetModel,
                    maybePrices: params.maybePrices,
                    connected: params.connected
                ),
                genericParams: genericParams
            )
        }

        let tokenViewModel = AssetViewModel(
            symbol: params.group.multichainToken.symbol,
            imageViewModel: assetIconViewModelFactory.createAssetIconViewModel(
                for: params.group.multichainToken.icon
            )
        )

        let balanceViewModel = createBalanceViewModel(
            for: params,
            assetInfo: assetInfo,
            genericParams: genericParams
        )

        return AssetListTokenGroupViewModel(
            token: tokenViewModel,
            assets: assetViewModels,
            balance: balanceViewModel
        )
    }

    func createTokenGroupAssetViewModel(
        params: AssetListTokenGroupAssetViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListTokenGroupAssetViewModel? {
        let assetInfo = AssetListPresenterHelpers.createAssetAccountInfo(
            from: params.assetModel,
            chain: params.assetModel.chainAssetModel.chain,
            maybePrices: params.maybePrices
        )

        let chainAssetViewModel = chainAssetViewModelFactory.createViewModel(
            from: params.assetModel.chainAssetModel
        )

        let balanceViewModel = createBalanceViewModel(
            using: assetInfo,
            connected: params.connected,
            genericParams: genericParams
        )

        return AssetListTokenGroupAssetViewModel(
            chainAssetId: params.assetModel.chainAssetModel.chainAssetId,
            chainAsset: chainAssetViewModel,
            balance: balanceViewModel
        )
    }

    func createNetworkGroupAssetViewModel(
        params: AssetListNetworkGroupAssetViewModelParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListNetworkGroupAssetViewModel {
        let balanceViewModel = createBalanceViewModel(
            using: params.assetAccountInfo,
            connected: params.connected,
            genericParams: genericParams
        )

        let assetInfo = params.assetAccountInfo.assetInfo

        let iconViewModel = assetIconViewModelFactory.createAssetIconViewModel(
            for: assetInfo.icon?.getPath(),
            defaultURL: assetInfo.icon?.getURL()
        )

        return AssetListNetworkGroupAssetViewModel(
            chainAssetId: ChainAssetId(chainId: params.chainId, assetId: params.assetAccountInfo.assetId),
            tokenName: assetInfo.symbol,
            icon: iconViewModel,
            balance: balanceViewModel
        )
    }
}
