import Foundation

final class EvmOnChainTransferSetupInteractor: EvmOnChainTransferInteractor {}

extension EvmOnChainTransferSetupInteractor: OnChainTransferSetupInteractorInputProtocol {
    func invalidateFee() {
        feeProxy.invalidate()
    }
}
