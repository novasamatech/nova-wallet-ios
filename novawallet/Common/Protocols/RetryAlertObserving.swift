import Foundation

struct RetryAlertId: Hashable {
    private let identifier = UUID()
}

protocol RetryAlertObserving: AnyObject {
    func didPresentRetryAlert(_ alert: RetryAlertId)
    func didTapRetry(_ alert: RetryAlertId)
}
