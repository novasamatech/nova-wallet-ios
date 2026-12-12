import UIKit
import Foundation_iOS

enum SwapNoAccountSheetViewModelFactory {
    static func createViewModel(
        walletType: MetaAccountModelType,
        chainAsset: ChainAsset,
        side: SwapTokenSelectionSide
    ) -> MessageSheetViewModel<UIImage, MessageSheetNoContentViewModel>? {
        let network = chainAsset.chain.name
        let symbol = chainAsset.asset.symbol
        let signer: ParitySignerType = walletType == .polkadotVault ? .vault : .legacy

        let message: ((_R.string.localizable, Locale) -> String)? = switch (walletType, side) {
        case (.ledger, .pay), (.genericLedger, .pay):
            { strings, _ in strings.swapsAddAccountLedgerPay(network, symbol) }
        case (.ledger, .receive), (.genericLedger, .receive):
            { strings, _ in strings.swapsAddAccountLedgerReceive(network, symbol) }
        case (.polkadotVault, .pay), (.paritySigner, .pay):
            { strings, locale in strings.swapsAddAccountVaultPay(signer.getName(for: locale), network, symbol) }
        case (.polkadotVault, .receive), (.paritySigner, .receive):
            { strings, locale in strings.swapsAddAccountVaultReceive(signer.getName(for: locale), network, symbol) }
        case (.watchOnly, .pay):
            { strings, _ in strings.swapsAddAccountWatchOnlyPay(symbol) }
        case (.watchOnly, .receive):
            { strings, _ in strings.swapsAddAccountWatchOnlyReceive(symbol) }
        case (.secrets, _), (.proxied, _), (.multisig, _):
            nil
        }

        guard let message else {
            return nil
        }

        return MessageSheetViewModel(
            title: LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.swapsAddAccountUnavailableTitle(network)
            },
            message: LocalizableResource { locale in
                message(R.string(preferredLanguages: locale.rLanguages).localizable, locale)
            },
            graphics: FeatureUnsupportedWalletType(walletType: walletType).sheetImage(),
            content: nil,
            mainAction: .okBackAction(for: {}),
            secondaryAction: nil
        )
    }
}
