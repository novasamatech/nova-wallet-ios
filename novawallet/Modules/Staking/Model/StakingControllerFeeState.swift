import Foundation

struct StakingControllerFeeState {
    var controllerId: AccountId? {
        didSet {
            if oldValue != controllerId {
                feeOrigin = nil
                hasBalance = false
            }
        }
    }

    var feeOrigin: AccountId?
    private var hasBalance = false

    var fundingOrigin: AccountId? {
        hasBalance && feeOrigin == controllerId ? controllerId : nil
    }

    mutating func receiveBalance(_ result: Result<AssetBalance?, Error>, for accountId: AccountId) -> Bool {
        guard accountId == controllerId else {
            return false
        }

        // A successful subscription with no stored record represents a zero balance.
        switch result {
        case .success:
            hasBalance = true
        case .failure:
            hasBalance = false
        }

        return true
    }
}
