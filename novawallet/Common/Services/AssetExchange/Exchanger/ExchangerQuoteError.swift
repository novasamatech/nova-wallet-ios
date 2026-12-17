import Foundation

enum ExchangerQuoteError: Error, Equatable {
    case outOfRange(reason: ExchangerRangeReason, limits: ExchangerPayLimits, payAsset: ChainAsset)
    case regionRefused
    case unavailable(ExchangerApiError)
}

extension ExchangerQuoteError: AssetExchangeRouteBlockingError {
    var blockingPriority: Int {
        switch self {
        case .unavailable:
            1
        case .outOfRange:
            2
        case .regionRefused:
            3
        }
    }
}
