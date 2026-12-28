import Foundation
import NovaAnalytics

enum FunnelStep {
    case initiated
    case confirmed
    case completed
    case failed(Error)
}

enum FunnelProceedPoint {
    case initiated
    case confirmed
    case completed
}

final class FunnelTracker<Family: AnalyticsFunnelFamily> {
    var subject: Family.Subject

    private(set) var isProceeded = false

    private let stage: Family.Stage
    private let proceedsOn: FunnelProceedPoint
    private let tracker: AnalyticsTrackingProtocol

    init(
        subject: Family.Subject,
        stage: Family.Stage,
        proceedsOn: FunnelProceedPoint,
        tracker: AnalyticsTrackingProtocol = AnalyticsFacadeFactory.createDefault()
    ) {
        self.subject = subject
        self.stage = stage
        self.proceedsOn = proceedsOn
        self.tracker = tracker
    }

    deinit {
        guard !isProceeded else {
            return
        }

        send(Family.abandoned(subject, stage: stage))
    }

    func record(_ step: FunnelStep) {
        if step.proceedPoint == proceedsOn {
            markProceeded()
        }

        send(event(for: step))
    }

    func markProceeded() {
        isProceeded = true
    }
}

private extension FunnelTracker {
    func event(for step: FunnelStep) -> AnalyticsEvent? {
        switch step {
        case .initiated:
            return Family.initiated(subject)
        case .confirmed:
            return Family.confirmed(subject)
        case .completed:
            return Family.completed(subject)
        case let .failed(error):
            return Family.failed(subject, error: error)
        }
    }

    func send(_ event: AnalyticsEvent?) {
        guard let event else {
            return
        }

        tracker.track(event)
    }
}

private extension FunnelStep {
    var proceedPoint: FunnelProceedPoint? {
        switch self {
        case .initiated:
            return .initiated
        case .confirmed:
            return .confirmed
        case .completed:
            return .completed
        case .failed:
            return nil
        }
    }
}
