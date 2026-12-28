import Foundation

extension ConnectionApiKeys {
    static func getKey(by name: String) -> String? {
        switch name {
        case "DWELLIR_API_KEY":
            return EnviromentVariables.variable(named: "DWELLIR_API_KEY") ?? Self.dwellirApiKey
        default:
            return nil
        }
    }
}
