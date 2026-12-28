import Foundation

enum DataValidationId: Equatable {
    case fee
    case balance
    case feeReserve
    case minStake
    case tradesAvailable
    case quoteAvailable
    case slippageTolerance
    case priceImpact
    case realtimeQuote
    case positionsFresh
    case rootUnlockInterval
    case sellExceedsAvailable
    case sellBelowMinimumOut
    case sellRemainderSwept
    case sellRemainderErased
    case claimNotPending
}

enum DataValidationAsyncOutcome: Equatable {
    case rateUpdateShown
    case liquidityUnavailable
}

enum DataValidationEvent: Equatable {
    case stopped(DataValidationId?, DataValidationProblem)
    case resumed
    case released
    case asyncOutcome(DataValidationAsyncOutcome)
}

protocol DataValidationObserving: AnyObject {
    func didObserveValidation(_ event: DataValidationEvent, runner: ObjectIdentifier)
}
