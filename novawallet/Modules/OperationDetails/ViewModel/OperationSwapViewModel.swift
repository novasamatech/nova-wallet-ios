import Foundation

struct OperationSwapViewModel {
    let assetIn: SwapAssetAmountViewModel
    let assetOut: SwapAssetAmountViewModel
    var isReceiveFinal = true
    var steps: [SwapExecutionStepViewModel] = []
    var connectionMessage: String?
    var message: String?
    let rate: String
    var route: [SwapRouteItemView.ItemViewModel] = []
    let fee: BalanceViewModelProtocol?
    let wallet: WalletAccountViewModel?
    var recipient: SwapOperationRecipientViewModel?
    var exchangeId: String?
    var depositAddress: String?
    let transactionHash: String?
    var payoutHash: String?
    var refundHash: String?
}
