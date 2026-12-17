import Foundation
import BigInt
import Operation_iOS

protocol GiftReclaimWrapperFactoryProtocol {
    func quoteGift(
        _ gift: GiftModel,
        selectedWallet: MetaAccountModel
    ) -> CompoundOperationWrapper<GiftSpendQuote>

    func reclaimGift(
        _ gift: GiftModel,
        selectedWallet: MetaAccountModel,
        confirmedAmount: BigUInt
    ) -> CompoundOperationWrapper<Void>
}

enum GiftSpendError: Error {
    case insufficientBalance
    case amountChanged(BigUInt)
    case insufficientFee
}

struct GiftSpendQuote {
    let canShare: Bool
    let reclaimAmount: BigUInt
    let fee: EvmFeeModel?

    init(amount: BigUInt) {
        canShare = true
        reclaimAmount = amount
        fee = nil
    }

    init(
        amount: BigUInt,
        balance: BigUInt,
        fee: EvmFeeModel,
        isNative: Bool,
        gasBalance: BigUInt? = nil
    ) {
        guard isNative else {
            canShare = false
            if let gasBalance, gasBalance >= fee.forcingLegacy().reserve {
                reclaimAmount = min(amount, balance)
            } else {
                reclaimAmount = 0
            }
            self.fee = fee
            return
        }

        canShare = balance >= amount + fee.reserve
        let legacyFee = fee.forcingLegacy().reserve
        reclaimAmount = balance > legacyFee ? min(amount, balance - legacyFee) : 0
        self.fee = fee
    }

    func validateReclaim(confirmedAmount: BigUInt) throws {
        guard reclaimAmount > 0 else { throw GiftSpendError.insufficientFee }
        guard reclaimAmount == confirmedAmount else { throw GiftSpendError.amountChanged(reclaimAmount) }
    }
}
