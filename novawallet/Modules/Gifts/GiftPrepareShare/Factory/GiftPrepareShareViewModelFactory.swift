import Foundation
import BigInt
import Lottie

protocol GiftPrepareShareViewModelFactoryProtocol {
    func reclaimAmount(_ amount: BigUInt, chainAsset: ChainAsset, locale: Locale) -> String

    func createViewModel(
        for chainAsset: ChainAsset,
        gift: GiftModel,
        locale: Locale
    ) -> GiftPrepareViewModel?

    func createShareItems(
        from sharingPayload: GiftSharingPayload,
        gift: GiftModel,
        chainAsset: ChainAsset,
        locale: Locale
    ) -> [Any]
}

final class GiftPrepareShareViewModelFactory {
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let assetIconViewModelFactory: AssetIconViewModelFactoryProtocol
    let universalLinkFactory: UniversalLinkFactoryProtocol

    init(
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        assetIconViewModelFactory: AssetIconViewModelFactoryProtocol,
        universalLinkFactory: UniversalLinkFactoryProtocol
    ) {
        self.balanceViewModelFactory = balanceViewModelFactory
        self.assetIconViewModelFactory = assetIconViewModelFactory
        self.universalLinkFactory = universalLinkFactory
    }
}

private extension GiftPrepareShareViewModelFactory {
    func createAnimation(for asset: AssetModel) -> LottieAnimation? {
        let tokenAnimationName = "\(asset.symbol)_packing"
        let fallbackAnimationName = "Default_packing"

        let animation = LottieAnimation.named(tokenAnimationName, bundle: .main)
            ?? LottieAnimation.named(fallbackAnimationName, bundle: .main)

        return animation
    }
}

extension GiftPrepareShareViewModelFactory: GiftPrepareShareViewModelFactoryProtocol {
    func reclaimAmount(_ amount: BigUInt, chainAsset: ChainAsset, locale: Locale) -> String {
        guard chainAsset.asset.isAnyEvm else {
            return balanceViewModelFactory.amountFromValue(
                amount.decimal(assetInfo: chainAsset.assetDisplayInfo)
            ).value(for: locale)
        }

        return Self.formatReclaimAmount(amount, asset: chainAsset.asset, locale: locale)
    }

    static func formatReclaimAmount(_ amount: BigUInt, asset: AssetModel, locale: Locale) -> String {
        let precision = Int(asset.precision)
        let digits = String(amount)
        let padded = String(repeating: "0", count: max(0, precision + 1 - digits.count)) + digits
        var fraction = padded.suffix(precision)

        while fraction.last == "0" {
            fraction.removeLast()
        }

        var value = String(padded.dropLast(precision))
        if !fraction.isEmpty {
            value += locale.decimalSeparator ?? "."
            value += fraction
        }

        return value + asset.displayInfo.symbolValueSeparator + asset.symbol
    }

    func createViewModel(
        for chainAsset: ChainAsset,
        gift: GiftModel,
        locale: Locale
    ) -> GiftPrepareViewModel? {
        guard let animation = createAnimation(for: chainAsset.asset) else { return nil }

        let localizedStrings = R.string(preferredLanguages: locale.rLanguages).localizable

        let assetDisplayInfo = chainAsset.assetDisplayInfo

        let isCompleted = chainAsset.asset.isEvmNative && gift.status.isCompleted
        let title: String
        if isCompleted {
            title = gift.status == .claimed
                ? localizedStrings.giftStatusClaimed()
                : localizedStrings.giftStatusReclaimed()
        } else {
            title = localizedStrings.giftPreparedTitle()
        }

        let amount = balanceViewModelFactory.amountFromValue(
            gift.amount.decimal(assetInfo: assetDisplayInfo)
        ).value(for: locale)

        let assetIcon = assetIconViewModelFactory.createAssetIconViewModel(from: assetDisplayInfo)

        let actionTitle = isCompleted ? nil : localizedStrings.giftPreparedShareActionTitle()

        return GiftPrepareViewModel(
            title: title,
            animation: animation,
            amount: amount,
            assetIcon: assetIcon,
            actionTitle: actionTitle
        )
    }

    func createShareItems(
        from sharingPayload: GiftSharingPayload,
        gift: GiftModel,
        chainAsset: ChainAsset,
        locale: Locale
    ) -> [Any] {
        let url = universalLinkFactory.createUrlForGift(
            seed: sharingPayload.seed,
            chainId: sharingPayload.chainId,
            symbol: sharingPayload.assetSymbol
        )

        guard let urlString = url?.absoluteString else { return [] }

        let amount = balanceViewModelFactory.amountFromValue(
            gift.amount.decimal(assetInfo: chainAsset.asset.displayInfo)
        ).value(for: locale)

        let message = R.string(
            preferredLanguages: locale.rLanguages
        ).localizable.giftShareMessage(
            amount,
            urlString
        )

        let items: [Any] = [
            message
        ]

        return items
    }
}
