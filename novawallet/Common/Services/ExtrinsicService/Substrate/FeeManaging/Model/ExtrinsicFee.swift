import Foundation
import BigInt

struct ExtrinsicFeePayer: Equatable {
    enum Reason: Equatable {
        case delegate
    }

    let accountId: AccountId?
    let reason: Reason
}

protocol ExtrinsicFeeProtocol {
    var amount: BigUInt { get }
    var displayAmount: BigUInt { get }
    var payer: ExtrinsicFeePayer? { get }
    var originAccountId: AccountId? { get }
    var weight: Substrate.Weight { get }
}

extension ExtrinsicFeeProtocol {
    var displayAmount: BigUInt {
        amount
    }

    var originAccountId: AccountId? { nil }

    var payerAccountId: AccountId? {
        guard let originAccountId else {
            return nil
        }

        // An unresolved delegate must never fall back to the account it represents.
        if let payer {
            return payer.accountId
        }

        return originAccountId
    }

    var amountForCurrentAccount: BigUInt? {
        payer == nil ? amount : nil
    }
}

struct ExtrinsicFee: ExtrinsicFeeProtocol {
    let amount: BigUInt
    let displayAmount: BigUInt
    let payer: ExtrinsicFeePayer?
    let originAccountId: AccountId?
    let weight: Substrate.Weight

    init?(dispatchInfo: RuntimeDispatchInfo, sender: ExtrinsicSenderResolution) {
        guard let amount = BigUInt(dispatchInfo.fee) else {
            return nil
        }

        self.amount = amount
        displayAmount = amount
        weight = dispatchInfo.weight

        switch sender {
        case let .current(account):
            originAccountId = account.accountId
            payer = nil
        case let .delegate(delegate):
            originAccountId = delegate.canSignWithDelegate ? delegate.delegatedAccount.accountId : nil
            payer = ExtrinsicFeePayer(accountId: delegate.delegateAccount?.chainAccount.accountId, reason: .delegate)
        }
    }

    init(
        amount: BigUInt,
        displayAmount: BigUInt? = nil,
        payer: ExtrinsicFeePayer?,
        originAccountId: AccountId? = nil,
        weight: Substrate.Weight
    ) {
        self.amount = amount
        self.displayAmount = displayAmount ?? amount
        self.payer = payer
        self.originAccountId = originAccountId
        self.weight = weight
    }

    static func commonOriginAccountId(for fees: [ExtrinsicFeeProtocol]) -> AccountId? {
        guard let first = fees.first, fees.allSatisfy({
            $0.originAccountId == first.originAccountId && $0.payer == first.payer
        }) else {
            return nil
        }

        return first.originAccountId
    }

    static func zero() -> ExtrinsicFee {
        .init(amount: 0, payer: nil, weight: .zero)
    }
}
