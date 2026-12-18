import Foundation

protocol SwapOperationViewProtocol: ControllerBackedProtocol {
    func didReceive(viewModel: SwapOperationViewModel)
}

protocol SwapOperationPresenterProtocol: AnyObject {
    func setup()
    func select(row: SwapOperationRow)
    func performAction()
}

protocol SwapOperationWireframeProtocol: AlertPresentable, ErrorPresentable, AddressOptionsPresentable,
    OperationIdOptionsPresentable, ShortTextInfoPresentable, CopyPresentable, WebPresentable {
    func showRoute(from view: SwapOperationViewProtocol, context: SwapOperationContextObservable)
    func showSwapSetup(from view: SwapOperationViewProtocol?, state: SwapSetupInitState)
}

enum SwapOperationRow {
    case route
    case rate
    case networkFee
    case account
    case recipient
    case exchangeId
    case depositAddress
    case depositHash
    case payoutHash
    case refundHash
}
