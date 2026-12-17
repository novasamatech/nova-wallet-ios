import Foundation

final class EvmGiftTransferSetupInteractor: EvmGiftTransferInteractor {}

extension EvmGiftTransferSetupInteractor: GiftTransferSetupInteractorInputProtocol {
    func invalidateFee() {
        feeProxy.invalidate()
    }
}
