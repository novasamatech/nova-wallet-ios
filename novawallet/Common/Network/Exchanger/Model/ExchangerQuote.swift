import Foundation

struct ExchangerPair: Hashable {
    let pay: ChainAssetId
    let receive: ChainAssetId
}

enum ExchangerQuoteSide: Equatable {
    case pay(Balance)
    case receive(Balance)
}

enum ExchangerRangeReason: String, Decodable, Equatable {
    case belowMinimum = "below_minimum"
    case aboveMaximum = "above_maximum"
}

struct ExchangerPayLimits: Equatable {
    let min: Balance
    let max: Balance?
}

struct ExchangerQuote: Equatable {
    let pair: ExchangerPair
    let payAmount: Balance
    let receiveEstimate: Balance
    let limits: ExchangerPayLimits
    let durationMinutes: ClosedRange<Int>?
    let warning: String?
}

enum ExchangerQuoteAnswer: Equatable {
    case quote(ExchangerQuote)
    case outOfRange(reason: ExchangerRangeReason, limits: ExchangerPayLimits)
}

struct ExchangerQuoteRequest {
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let requested: ExchangerQuoteSide

    var pair: ExchangerPair {
        ExchangerPair(pay: payAsset.chainAssetId, receive: receiveAsset.chainAssetId)
    }
}

struct ExchangerOrderRequest {
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let payAmount: Balance
    let payoutAddress: AccountAddress
    let refundAddress: AccountAddress
}

extension ExchangerQuoteAnswer {
    init(answer: ExchangerApi.QuoteAnswer, request: ExchangerQuoteRequest) throws {
        let payPrecision = request.payAsset.asset.precision
        let receivePrecision = request.receiveAsset.asset.precision

        switch answer {
        case let .outOfRange(outOfRange):
            self = .outOfRange(
                reason: outOfRange.reason,
                limits: ExchangerPayLimits(limits: outOfRange.limits, precision: payPrecision)
            )
        case let .quote(quote):
            let duration = try quote.durationMinutes.map { duration in
                guard duration.min >= 0, duration.min <= duration.max else {
                    throw ExchangerApiError.contractMismatch
                }

                return duration.min ... duration.max
            }

            let payAmount = ExchangerAmountFormatter.roundedDownToGrid(
                quote.payAmount.balance(precision: payPrecision, rounding: .floor),
                precision: payPrecision
            )

            if case let .pay(requestedAmount) = request.requested,
               ExchangerAmountFormatter.roundedDownToGrid(requestedAmount, precision: payPrecision) != payAmount {
                throw ExchangerApiError.contractMismatch
            }

            let limits = ExchangerPayLimits(limits: quote.limits, precision: payPrecision)

            if let reason = limits.outOfRangeReason(for: payAmount) {
                self = .outOfRange(reason: reason, limits: limits)
                return
            }

            self = .quote(
                ExchangerQuote(
                    pair: request.pair,
                    payAmount: payAmount,
                    receiveEstimate: quote.receiveAmount.balance(precision: receivePrecision, rounding: .floor),
                    limits: limits,
                    durationMinutes: duration,
                    warning: quote.warning
                )
            )
        }
    }
}

private extension ExchangerPayLimits {
    init(limits: ExchangerApi.Limits, precision: UInt16) {
        min = ExchangerAmountFormatter.roundedUpToGrid(
            limits.minPayAmount.balance(precision: precision, rounding: .ceiling),
            precision: precision
        )

        max = limits.maxPayAmount.map {
            ExchangerAmountFormatter.roundedDownToGrid(
                $0.balance(precision: precision, rounding: .floor),
                precision: precision
            )
        }
    }

    func outOfRangeReason(for payAmount: Balance) -> ExchangerRangeReason? {
        if payAmount < min {
            return .belowMinimum
        }

        if let max, payAmount > max {
            return .aboveMaximum
        }

        return nil
    }
}
