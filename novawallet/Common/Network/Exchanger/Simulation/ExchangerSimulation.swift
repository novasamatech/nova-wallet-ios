#if F_DEV
    import Foundation
    import Keystore_iOS
    import NovaAuth

    enum ExchangerSimulationScenario: String, CaseIterable {
        case completed
        case refunded
        case failed
        case onHold = "on_hold"
        case expired
        case unknown
        case belowMinimum = "below_minimum"
        case aboveMaximum = "above_maximum"
        case warning
        case quoteWithoutDetails = "quote_without_details"
        case pairUnavailable = "pair_unavailable"
        case invalidAddress = "invalid_address"
        case orderNotFound = "order_not_found"
        case rateLimited = "rate_limited"
        case providerUnavailable = "provider_unavailable"
        case upstreamUnavailable = "upstream_unavailable"
        case upstreamInvalidResponse = "upstream_invalid_response"
        case slow
    }

    enum ExchangerSimulationError: Error {
        case realOrder
    }

    extension ExchangerSimulation {
        static let headerName = "X-Nova-Simulation"

        static func isSimulatedOrderId(_ orderId: String) -> Bool {
            let prefix = "simulated"

            guard orderId.hasPrefix(prefix) else {
                return false
            }

            let digits = orderId.utf8.dropFirst(prefix.utf8.count)

            return digits.count == 14 && digits.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
        }
    }

    final class ExchangerSettingsSimulation {
        static let shared = ExchangerSettingsSimulation(settingsManager: SettingsManager.shared)

        private let settingsManager: SettingsManagerProtocol

        init(settingsManager: SettingsManagerProtocol) {
            self.settingsManager = settingsManager
        }

        var scenario: ExchangerSimulationScenario? {
            get {
                settingsManager.exchangerSimulationScenario
            }

            set {
                settingsManager.exchangerSimulationScenario = newValue
            }
        }
    }

    extension ExchangerSettingsSimulation: ExchangerSimulating {
        func headers(for route: ExchangerApiRoute) -> [String: String] {
            guard let scenario else {
                return [:]
            }

            switch route {
            case .quote, .order, .orderStatus:
                return [ExchangerSimulation.headerName: scenario.rawValue]
            case .regionCheck, .assets:
                return [:]
            }
        }

        func check(_ response: NovaAuthResponse, for route: ExchangerApiRoute) throws {
            guard route == .order, (200 ..< 300).contains(response.response.statusCode) else {
                return
            }

            let orderId = try? JSONDecoder().decode(CreatedOrderId.self, from: response.body).orderId

            guard let orderId, ExchangerSimulation.isSimulatedOrderId(orderId) else {
                throw ExchangerSimulationError.realOrder
            }
        }
    }

    private struct CreatedOrderId: Decodable {
        let orderId: String
    }

    extension SettingsManagerProtocol {
        var exchangerSimulationScenario: ExchangerSimulationScenario? {
            get {
                string(for: SettingsKey.exchangerSimulationScenario.rawValue).flatMap {
                    ExchangerSimulationScenario(rawValue: $0)
                }
            }

            set {
                if let newValue {
                    set(value: newValue.rawValue, for: SettingsKey.exchangerSimulationScenario.rawValue)
                } else {
                    removeValue(for: SettingsKey.exchangerSimulationScenario.rawValue)
                }
            }
        }
    }
#endif
