import Foundation

enum SwapExecutionViewModel {
    struct InProgress {
        let remainedTimeViewModel: CountdownLoadingView.ViewModel
        let currentOperation: String
        let details: String
    }

    struct Completed {
        let time: String
        let amount: String
        let viewAssetTitle: String?
    }

    struct Failed {
        let time: String
        var message: String?
    }

    struct Waiting {
        let currentStage: String
        let details: String
        var isStatusUnavailable = false
        var alert: String?
    }

    struct ExchangeOutcome {
        let status: SwapHistoryDisplayStatus
        let time: String
        let message: String?
        let offersSupport: Bool
    }

    case inProgress(InProgress)
    case completed(Completed)
    case failed(Failed)
    case waiting(Waiting)
    case exchangeOutcome(ExchangeOutcome)
}
