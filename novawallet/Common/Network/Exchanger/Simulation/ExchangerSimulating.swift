import Foundation
import NovaAuth

protocol ExchangerSimulating {
    func headers(for route: ExchangerApiRoute) -> [String: String]
    func check(_ response: NovaAuthResponse, for route: ExchangerApiRoute) throws
}

enum ExchangerSimulation {
    static var current: ExchangerSimulating? {
        #if F_DEV
            ExchangerSettingsSimulation.shared
        #else
            nil
        #endif
    }
}
