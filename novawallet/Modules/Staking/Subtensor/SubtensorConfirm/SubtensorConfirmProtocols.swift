import Foundation
import NovaModuleSeam

@ModuleSeam
protocol SubtensorConfirmViewProtocol: ControllerBackedProtocol, LoadableViewProtocol {
    func didReceiveWallet(viewModel: DisplayWalletViewModel)
    func didReceiveAccount(viewModel: DisplayAddressViewModel)
    func didReceiveValidator(viewModel: DisplayAddressViewModel)
    func didReceiveTileIcons(viewModel: SubtensorConfirmTileIconsViewModel)
    func didReceive(viewModel: SubtensorConfirmViewModel)
    func didReceiveShield(viewModel: SubtensorConfirmShieldViewModel?)
}

@ModuleSeam
protocol SubtensorConfirmPresenterProtocol: AnyObject {
    func setup()
    func confirm()
    func selectAccount()
    func selectValidator()
    func showSwapRateInfo()
    func showSlippageInfo()
    func showAvgBuyPriceInfo()
    func showYouWillEarnInfo()
    func showNetworkFeeInfo()
    func toggleShield()
}

@ModuleSeam
protocol SubtensorConfirmWireframeProtocol: AlertPresentable, ErrorPresentable, FeeRetryable,
    CommonRetryable, MessageSheetPresentable, SubtensorErrorPresentable, SubtensorClaimErrorPresentable,
    AddressOptionsPresentable, SubtensorInfoSheetPresentable, SubtensorValidatorInfoPresentable,
    SubtensorOperationResultPresenting {}

extension SubtensorConfirmViewProtocolSeam: SubtensorConfirmViewProtocolForwarding {}
extension SubtensorConfirmPresenterProtocolSeam: SubtensorConfirmPresenterProtocolForwarding {}
extension SubtensorConfirmWireframeProtocolSeam: SubtensorConfirmWireframeProtocolForwarding {}
