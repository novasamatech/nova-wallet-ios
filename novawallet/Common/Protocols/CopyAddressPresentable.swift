import UIKit
import Keystore_iOS
import NovaModuleSeam

@ModuleSeam(refining: ModalAlertPresenting.self, UnifiedAddressPopupPresentable.self)
protocol CopyAddressPresentable {
    func copyAddress(
        from view: ControllerBackedProtocol?,
        address: String,
        locale: Locale
    )
}

extension CopyAddressPresentable where Self: ModalAlertPresenting {
    func copyAddress(
        from view: ControllerBackedProtocol?,
        address: String,
        locale: Locale
    ) {
        UIPasteboard.general.string = address

        let title = R.string(preferredLanguages: locale.rLanguages).localizable.commonCopied()

        presentSuccessNotification(
            title,
            from: view
        )
    }
}

extension CopyAddressPresentable where Self: ModalAlertPresenting & UnifiedAddressPopupPresentable {
    func copyAddressCheckingFormat(
        from view: ControllerBackedProtocol?,
        address: String,
        chain: ChainModel,
        locale: Locale
    ) {
        let hideUnifiedAddressPopup = SettingsManager.shared.hideUnifiedAddressPopup

        if
            let legacyAddress = try? address.toLegacySubstrateAddress(for: chain.chainFormat),
            !hideUnifiedAddressPopup {
            presentUnifiedAddressPopup(
                from: view,
                newAddress: address,
                legacyAddress: legacyAddress
            )
        } else {
            copyAddress(
                from: view,
                address: address,
                locale: locale
            )
        }
    }
}
