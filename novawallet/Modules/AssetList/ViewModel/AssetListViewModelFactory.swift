import Foundation
import SubstrateSdk
import Foundation_iOS
import BigInt

struct AssetListHeaderParams {
    struct Wallet {
        let identifier: String
        let walletIdenticon: Data?
        let walletType: MetaAccountModelType
        let walletConnectSessionsCount: Int
        let hasWalletsUpdates: Bool
    }

    let title: String
    let wallet: Wallet
    let total: LoadableViewModelState<Decimal>
    let locks: [AssetListAssetAccountInfo]?
    let hasSwaps: Bool
    let hasGifts: Bool
}

protocol AssetListViewModelFactoryProtocol: AssetListAssetViewModelFactoryProtocol {
    var selectedCurrencyId: Int { get }

    func createHeaderViewModel(
        params: AssetListHeaderParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListHeaderViewModel

    func createOrganizerViewModel(
        from nfts: [NftModel],
        operations: [Multisig.PendingOperation],
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListOrganizerViewModel?
}

final class AssetListViewModelFactory: AssetListAssetViewModelFactory {
    let quantityFormatter: LocalizableResource<NumberFormatter>
    let nftDownloadService: NftFileDownloadServiceProtocol

    private lazy var iconGenerator = NovaIconGenerator()

    init(
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol,
        assetFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        chainAssetViewModelFactory: ChainAssetViewModelFactoryProtocol,
        assetIconViewModelFactory: AssetIconViewModelFactoryProtocol,
        percentFormatter: LocalizableResource<NumberFormatter>,
        quantityFormatter: LocalizableResource<NumberFormatter>,
        nftDownloadService: NftFileDownloadServiceProtocol,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.quantityFormatter = quantityFormatter
        self.nftDownloadService = nftDownloadService

        super.init(
            chainAssetViewModelFactory: chainAssetViewModelFactory,
            priceAssetInfoFactory: priceAssetInfoFactory,
            assetFormatterFactory: assetFormatterFactory,
            percentFormatter: percentFormatter,
            assetIconViewModelFactory: assetIconViewModelFactory,
            currencyManager: currencyManager
        )
    }
}

// MARK: - Private

private extension AssetListViewModelFactory {
    func createTotalPrice(
        for params: AssetListHeaderParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> LoadableViewModelState<SecuredViewModel<AssetListTotalAmountViewModel>> {
        params.total.map { total in
            let formattedPrice = formattingCache.formatPrice(
                total,
                info: priceAssetInfoFactory.createAssetBalanceDisplayInfo(from: currencyManager.selectedCurrency.id),
                useSuffixForBigNumbers: false,
                locale: genericParams.locale
            )
            let viewModel = AssetListTotalAmountViewModel(
                amount: formattedPrice,
                decimalSeparator: genericParams.locale.decimalSeparator
            )

            return .wrapped(viewModel, with: genericParams.privacyModeEnabled)
        }
    }

    func createLocksViewModel(
        for locks: [AssetListAssetAccountInfo]?,
        genericParams: ViewModelFactoryGenericParams
    ) -> SecuredViewModel<String>? {
        locks.map { items in
            let currencyId = items.compactMap { $0.priceData?.currencyId }.first
            let amount = formatPrice(from: items, currencyId: currencyId, locale: genericParams.locale)
            return .wrapped(amount, with: genericParams.privacyModeEnabled)
        }
    }

    func createNftsViewModel(
        from nfts: [NftModel],
        locale: Locale
    ) -> AssetListNftsViewModel {
        let numberOfNfts = NSNumber(value: nfts.count)
        let count = quantityFormatter.value(for: locale).string(from: numberOfNfts) ?? ""

        let viewModels: [NftMediaViewModelProtocol] = nfts.filter { nft in
            nft.media != nil || nft.metadata != nil
        }.prefix(3).compactMap { nft in
            if
                let media = nft.media,
                let gatewayImageUrl = nftDownloadService.imageUrl(from: media) {
                return NftImageViewModel(url: gatewayImageUrl)
            }

            if let media = nft.media, let url = URL(string: media) {
                return NftImageViewModel(url: url)
            }

            if let metadata = nft.metadata, let metadataString = String(data: metadata, encoding: .utf8) {
                return NftMediaViewModel(
                    metadataReference: metadataString,
                    aliases: NftMediaAlias.list,
                    downloadService: nftDownloadService
                )
            }

            return nil
        }

        return AssetListNftsViewModel(
            totalCount: .loaded(
                value: TitleIconViewModel(title: count, icon: nil)
            ),
            mediaViewModels: viewModels
        )
    }

    func createMultisigOperationsViewModel(
        from operations: [Multisig.PendingOperation],
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListMultisigOperationsViewModel {
        let numberOfOperations = NSNumber(value: operations.count)
        let count = quantityFormatter.value(for: genericParams.locale).string(from: numberOfOperations) ?? ""

        return AssetListMultisigOperationsViewModel(
            totalCount: .wrapped(
                TitleIconViewModel(title: count, icon: R.image.iconPending()),
                with: genericParams.privacyModeEnabled
            )
        )
    }
}

// MARK: - AssetListViewModelFactoryProtocol

extension AssetListViewModelFactory: AssetListViewModelFactoryProtocol {
    var selectedCurrencyId: Int { currencyManager.selectedCurrency.id }

    func createHeaderViewModel(
        params: AssetListHeaderParams,
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListHeaderViewModel {
        let icon = params.wallet.walletIdenticon.flatMap { try? iconGenerator.generateFromAccountId($0) }
        let walletSwitch = WalletSwitchViewModel(
            identifier: params.wallet.identifier,
            type: WalletsListSectionViewModel.SectionType(walletType: params.wallet.walletType),
            iconViewModel: icon.map { DrawableIconViewModel(icon: $0) },
            hasNotification: params.wallet.hasWalletsUpdates
        )

        let walletConnectSessionsCount = params.wallet.walletConnectSessionsCount
        let formattedWalletConnectSessionsCount: String? = if walletConnectSessionsCount > 0 {
            quantityFormatter.value(
                for: genericParams.locale
            ).string(from: NSNumber(value: walletConnectSessionsCount))
        } else {
            nil
        }

        let amount = createTotalPrice(for: params, genericParams: genericParams)
        let locks = createLocksViewModel(for: params.locks, genericParams: genericParams)

        return AssetListHeaderViewModel(
            walletConnectSessionsCount: formattedWalletConnectSessionsCount,
            title: params.title,
            amount: amount,
            locksAmount: locks,
            walletSwitch: walletSwitch,
            hasSwaps: params.hasSwaps,
            hasGifts: params.hasGifts,
            privacyModelEnabled: genericParams.privacyModeEnabled
        )
    }

    func createOrganizerViewModel(
        from nfts: [NftModel],
        operations: [Multisig.PendingOperation],
        genericParams: ViewModelFactoryGenericParams
    ) -> AssetListOrganizerViewModel? {
        var items: [AssetListOrganizerItemViewModel] = []

        if !nfts.isEmpty {
            items.append(
                .nfts(
                    .wrapped(
                        createNftsViewModel(
                            from: nfts,
                            locale: genericParams.locale
                        ),
                        with: genericParams.privacyModeEnabled
                    )
                )
            )
        }
        if !operations.isEmpty {
            let multisigOperationsViewModel = createMultisigOperationsViewModel(
                from: operations,
                genericParams: genericParams
            )
            items.append(.pendingTransactions(multisigOperationsViewModel))
        }

        guard !items.isEmpty else { return nil }

        return AssetListOrganizerViewModel(items: items)
    }
}
