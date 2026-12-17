import Foundation

struct SwapOrderPresentation {
    let status: SwapHistoryDisplayStatus
    let order: ExchangerOrderRecord?
    let receivedAmount: Balance?
    let refundedAmount: Balance?
    let isConnectionLost: Bool

    init(
        record: SwapHistoryRecord?,
        receivePrecision: UInt16,
        depositPrecision: UInt16,
        isConnectionLost: Bool,
        date: Date = Date()
    ) {
        status = record?.displayStatus(at: date) ?? .pending
        order = record?.order
        receivedAmount = status == .completed ? record?.receivedAmount(precision: receivePrecision) : nil
        refundedAmount = status == .refunded
            ? order?.tracked.refundAmount?.balance(precision: depositPrecision, rounding: .floor)
            : nil
        self.isConnectionLost = isConnectionLost && order?.isDepositProvenAbsent != true
    }

    var exchangeId: String? { order?.orderId }

    var isRunning: Bool { [.pending, .statusUnavailable, .resultUnknown].contains(status) }

    var offersSupport: Bool {
        status == .onHold || (status == .failed && order?.isDepositProvenAbsent == false)
    }

    func message(locale: Locale) -> String? {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        switch status {
        case .failed where order != nil:
            return strings.swapsExchangeMessageFailed()
        case .onHold:
            return strings.swapsExchangeMessageOnHold()
        case .expired where order != nil:
            return strings.swapsExchangeMessageExpired()
        case .statusUnavailable:
            return strings.swapsExchangeMessageUnavailable()
        case .pending, .completed, .failed, .refunded, .expired, .resultUnknown:
            return nil
        }
    }

    func connectionMessage(locale: Locale) -> String? {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        return isConnectionLost ? strings.connectionErrorMessage_v2_2_0() : nil
    }

    static func refundMessage(
        amount: String?,
        token: String,
        network: String,
        originalPayment: String?,
        locale: Locale
    ) -> String {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        guard let originalPayment else {
            return amount.map { strings.swapsExchangeMessageRefundedFormat($0) }
                ?? strings.swapsExchangeMessageRefunded()
        }

        guard let amount else {
            return strings.swapsExchangeMessageMixedRefundedUnknown(token, network)
        }

        return strings.swapsExchangeMessageMixedRefunded(amount, network, originalPayment, token)
    }

    static func depositFailedMessage(
        amount: String,
        network: String,
        isMixed: Bool,
        hasTxHash: Bool,
        isReplaced: Bool = false,
        locale: Locale
    ) -> String {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        return if isReplaced {
            strings.swapsExchangeMessageDepositReplaced(amount)
        } else if isMixed {
            strings.swapsExchangeMessageMixedStopped(amount, network)
        } else if hasTxHash {
            strings.swapsExchangeMessageDepositFailedOnChain(amount)
        } else {
            strings.swapsExchangeMessageDepositFailed(amount)
        }
    }
}

extension SwapAssetAmountViewModel {
    func approximated(_ isEstimate: Bool) -> SwapAssetAmountViewModel {
        guard isEstimate else {
            return self
        }

        return SwapAssetAmountViewModel(
            imageViewModel: imageViewModel,
            hub: hub,
            amount: amount.approximatelyEqual(),
            price: price
        )
    }
}
