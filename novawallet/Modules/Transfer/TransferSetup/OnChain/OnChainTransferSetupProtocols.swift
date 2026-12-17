import BigInt
import Foundation

protocol OnChainTransferSetupInteractorInputProtocol: AnyObject {
    func invalidateFee()
    func setup()
    func estimateFee(for amount: OnChainTransferAmount<BigUInt>, recepient: AccountId?)
    func requestFeePaymentAvailability(for chainAsset: ChainAsset)
    func change(recepient: AccountId?)
    func change(feeAsset: ChainAsset?)
}

extension OnChainTransferSetupInteractorInputProtocol {
    func change(feeAsset _: ChainAsset?) {}
    func invalidateFee() {}
}

protocol OnChainTransferSetupInteractorOutputProtocol: AnyObject {
    func didReceiveSendingAssetSenderBalance(_ balance: AssetBalance)
    func didReceiveUtilityAssetSenderBalance(_ balance: AssetBalance)
    func didReceiveSendingAssetRecepientBalance(_ balance: AssetBalance)
    func didReceiveUtilityAssetRecepientBalance(_ balance: AssetBalance)
    func didReceiveFee(result: Result<FeeOutputModel, Error>)
    func didReceiveSendingAssetPrice(_ price: PriceData?)
    func didReceiveUtilityAssetPrice(_ price: PriceData?)
    func didReceiveUtilityAssetMinBalance(_ value: BigUInt)
    func didReceiveSendingAssetExistence(_ value: AssetBalanceExistence)
    func didReceiveCustomAssetFeeAvailable(_ available: Bool)
    func didCompleteSetup()
    func didReceiveError(_ error: Error)
}

protocol OnChainTransferSetupWireframeProtocol: AlertPresentable, ErrorPresentable,
    TransferErrorPresentable, PhishingErrorPresentable, FeeRetryable {
    func showConfirmation(
        from view: TransferSetupChildViewProtocol?,
        request: OnChainTransferConfirmation
    )
}

struct OnChainTransferConfirmation {
    let chainAsset: ChainAsset
    let feeAsset: ChainAsset
    let amount: OnChainTransferAmount<Decimal>
    let recipient: AccountAddress
    let refreshAfterReserveFailure: () -> Void
}
