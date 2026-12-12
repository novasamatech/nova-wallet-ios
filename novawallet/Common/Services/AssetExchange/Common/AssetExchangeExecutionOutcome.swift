import Foundation

enum AssetExchangeStepOutcome: Equatable {
    case amountOut(Balance)
    case handedOff(UUID)
}

enum AssetExchangeExecutionOutcome: Equatable {
    case completed(amountOut: Balance)
    case handedOff(UUID, remainingFromOperation: Int?)
}
