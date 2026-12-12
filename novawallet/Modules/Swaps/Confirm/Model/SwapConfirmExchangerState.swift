import Foundation
import Keystore_iOS

struct SwapConfirmExchangerDependencies {
    let settingsManager: SettingsManagerProtocol
    let termsURL: URL
}

struct SwapConfirmExchangerState {
    private(set) var hasSubmitted = false
    private(set) var isRegionRefused = false
    var showsTerms = false

    mutating func markSubmitted() {
        hasSubmitted = true
    }

    mutating func clearSubmission() {
        hasSubmitted = false
    }

    mutating func markRegionRefused() {
        isRegionRefused = true
    }
}
