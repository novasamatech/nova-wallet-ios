import Foundation
import NovaAnalytics

final class SubtensorDataRetryPairing {
    let data: SubtensorDataAnalytics

    private var handledEndpoint: BittensorDataEndpoint?
    private var boundAlerts: [RetryAlertId: BittensorDataEndpoint] = [:]

    init(screen: BittensorScreen) {
        data = SubtensorDataAnalytics(screen: screen)
    }

    func beginFailureHandling(_ endpoint: BittensorDataEndpoint) {
        handledEndpoint = endpoint
    }

    func endFailureHandling() {
        handledEndpoint = nil
    }

    func didPresentRetryAlert(_ alert: RetryAlertId) {
        guard let handledEndpoint else {
            return
        }

        boundAlerts[alert] = handledEndpoint
    }

    func didTapRetry(_ alert: RetryAlertId) {
        guard let endpoint = boundAlerts.removeValue(forKey: alert) else {
            return
        }

        data.trackRetry(endpoint)
    }
}
