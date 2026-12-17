import Foundation

struct SwapAssetAmountViewModel {
    let imageViewModel: ImageViewModelProtocol?
    let hub: NetworkViewModel
    let amount: String
    let price: String?
}

struct DifferenceViewModel {
    let details: String
    let attention: AttentionState
}

enum AttentionState {
    case high
    case medium
    case low
}

struct SwapDifferenceModel {
    let diff: Decimal
    let attention: AttentionState
}

struct SwapReviewExchangerViewModel {
    let receiveTitle: String
    let networkIcon: ImageViewModelProtocol?
    let recipient: WalletAccountViewModel?
    let showsExecutionTime: Bool
    let showsSlippage: Bool
    let warning: String?
}

struct SwapReviewTermsViewModel {
    let agreement: NSAttributedString
    let isAccepted: Bool
}
