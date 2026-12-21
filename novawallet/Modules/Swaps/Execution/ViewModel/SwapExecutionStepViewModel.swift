import Foundation

struct SwapExecutionStepViewModel {
    enum Status {
        case done
        case inProgress
        case failed(details: String?, fundsLocation: String?, canViewTransaction: Bool)
        case attention(details: String?)
        case refunded(details: String?)
        case notRun(number: String)
    }

    let title: String
    let status: Status
    var time: String?
    var subtitle: String?
}

struct SwapExecutionFoldedStepsViewModel {
    let summary: SwapExecutionStepViewModel?
    let steps: [SwapExecutionStepViewModel]
}

struct SwapExecutionStepsViewModel {
    let folded: SwapExecutionFoldedStepsViewModel?
    let steps: [SwapExecutionStepViewModel]
}
