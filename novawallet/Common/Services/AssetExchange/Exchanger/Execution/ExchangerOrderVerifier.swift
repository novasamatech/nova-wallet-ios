import Foundation

enum ExchangerOrderVerificationError: Error, Equatable {
    case payAmountMismatch
    case invalidDepositAddress
    case payoutMismatch
    case refundMismatch
    case notAwaitingDeposit
    case invalidOrderId
    case amountsOutOfBand
}

enum ExchangerOrderVerifier {
    static func verify(
        _ order: ExchangerCreatedOrder,
        against request: ExchangerOrderRequest,
        reviewed: ExchangerRateBand.Amounts?,
        band: ExchangerRateBand
    ) throws {
        guard order.payAmount == order.sentPayAmount else {
            throw ExchangerOrderVerificationError.payAmountMismatch
        }

        let payChainFormat = request.payAsset.chain.chainFormat

        guard
            !order.depositAddress.isEmpty,
            (try? order.depositAddress.toAccountId(using: payChainFormat)) != nil else {
            throw ExchangerOrderVerificationError.invalidDepositAddress
        }

        guard
            matches(
                order.payoutAddress,
                request.payoutAddress,
                format: request.receiveAsset.chain.chainFormat
            ) else {
            throw ExchangerOrderVerificationError.payoutMismatch
        }

        guard matches(order.refundAddress, request.refundAddress, format: payChainFormat) else {
            throw ExchangerOrderVerificationError.refundMismatch
        }

        guard order.state == .awaitingDeposit else {
            throw ExchangerOrderVerificationError.notAwaitingDeposit
        }

        guard ExchangerApi.isValidOrderId(order.orderId) else {
            throw ExchangerOrderVerificationError.invalidOrderId
        }

        let posted = ExchangerRateBand.Amounts(pay: request.payAmount, receive: order.receiveEstimate)

        guard let reviewed, band.contains(posted, reviewed: reviewed) else {
            throw ExchangerOrderVerificationError.amountsOutOfBand
        }
    }
}

private extension ExchangerOrderVerifier {
    static func matches(_ echoed: AccountAddress, _ requested: AccountAddress, format: ChainFormat) -> Bool {
        guard
            let echoedAccountId = try? echoed.toAccountId(using: format),
            let requestedAccountId = try? requested.toAccountId(using: format) else {
            return false
        }

        return echoedAccountId == requestedAccountId
    }
}
