import Foundation
import SubstrateSdk

extension JSONRPCError {
    var isEvmContractReverted: Bool { code == -32603 }

    var isDefinitiveEvmSendRejection: Bool {
        let normalizedMessage = message.lowercased().replacingOccurrences(of: "_", with: " ")

        guard !EvmSendRejectionMarkers.uncertain.contains(where: { normalizedMessage.contains($0) }) else {
            return false
        }

        return EvmSendRejectionMarkers.definitive.contains(where: { normalizedMessage.contains($0) })
    }
}

private enum EvmSendRejectionMarkers {
    static let uncertain: [String] = [
        "already known",
        "alreadyknown",
        "known transaction",
        "already imported",
        "nonce too low",
        "oldnonce",
        "replacement transaction underpriced",
        "gas price too low to replace",
        "underpriced",
        "less than block base fee",
        "exceeds block gas limit",
        "exceeds the configured cap",
        "only replay-protected",
        "oversized data"
    ]

    static let definitive: [String] = [
        "intrinsic gas too low",
        "priority fee per gas higher than max fee per gas",
        "priority fee higher than max fee per gas",
        "invalid sender",
        "invalid signature",
        "invalid chain id"
    ]
}
