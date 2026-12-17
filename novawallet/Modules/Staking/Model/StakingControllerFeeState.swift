import Foundation

struct StakingControllerFeeState {
    var controllerId: AccountId? {
        didSet {
            if oldValue != controllerId {
                hasBalance = false
                if clearsFeeOnControllerChange {
                    feeOrigin = nil
                }
            }
        }
    }

    var feeOrigin: AccountId?
    private var hasBalance = false
    private let clearsFeeOnControllerChange: Bool

    init(clearsFeeOnControllerChange: Bool = false) {
        self.clearsFeeOnControllerChange = clearsFeeOnControllerChange
    }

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
