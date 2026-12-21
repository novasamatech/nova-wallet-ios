import Foundation

enum AssetExchangeQuoteFailureKind: Equatable {
    case cannotFill
    case notReached

    init(error: Error) {
        switch error {
        case AssetConversionOperationError.quoteCalcFailed,
             AssetConversionOperationError.tradeDisabled,
             HydraOmnipoolApiError.runtimeError,
             HydraXYKSwapApiError.runtimeError,
             HydraStableswapApiError.runtimeError:
            self = .cannotFill
        default:
            self = .notReached
        }
    }
}
