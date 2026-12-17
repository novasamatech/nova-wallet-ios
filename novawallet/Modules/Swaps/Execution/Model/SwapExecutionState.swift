import Foundation
import Foundation_iOS

enum SwapExecutionState {
    struct Failure {
        let operationIndex: Int
        let date: Date
        let error: Error
        let txHash: ExtrinsicHash?
    }

    struct Exchange {
        let operationIndex: Int
        let recordId: UUID
        var record: SwapHistoryRecord?

        var order: ExchangerOrderRecord? { record?.order }
    }

    case inProgress(Int)
    case completed(date: Date, spentAmount: Balance?, receivedAmount: Balance?)
    case failed(Failure)
    case exchanging(Exchange)

    var settledAmountIn: Balance? {
        switch self {
        case let .completed(_, spentAmount, _):
            return spentAmount
        case let .exchanging(exchange):
            guard let record = exchange.record else {
                return nil
            }

            let isMixedRefund = record.routeKind == .mixed && record.status == .refunded

            return exchange.order?.state == .completed || isMixedRefund ? record.amountIn : nil
        case .inProgress, .failed:
            return nil
        }
    }
}

extension SwapExecutionState.Failure {
    func getErrorDetails(for locale: Locale) -> String? {
        if let verificationError = error as? XcmTransferVerifierError {
            return switch verificationError {
            case .verificationFailed:
                R.string(preferredLanguages: locale.rLanguages).localizable.swapDryRunFailedInlineMessage()
            }
        }

        if let dispatchError = error as? DispatchCallError {
            return dispatchError.toErrorContent(for: locale).message
        }

        return nil
    }
}
