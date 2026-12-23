import Foundation
import BigInt

final class EvmGiftTransferSetupInteractor: EvmGiftTransferInteractor {
    override func estimateFee(for amount: OnChainTransferAmount<BigUInt>, feeType: FeeType) {
        guard asset.isEvmNative, let transferable, amount.value == 0 || amount.value >= transferable else {
            super.estimateFee(for: amount, feeType: feeType)
            return
        }

        super.estimateFee(for: amount.map { _ in 1 }, feeType: feeType)
    }
}

extension EvmGiftTransferSetupInteractor: GiftTransferSetupInteractorInputProtocol {
    func invalidateFee() {
        feeProxy.invalidate()
    }
}
