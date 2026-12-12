import Foundation
import SubstrateSdk

extension JSONRPCError {
    var isEvmContractReverted: Bool { code == -32603 }

    func isDefinitiveEvmSendRejection(trustsNodePolicy: Bool) -> Bool {
        let normalizedMessage = message.lowercased().replacingOccurrences(of: "_", with: " ")

        guard !EvmSendRejectionMarkers.uncertain.contains(where: { normalizedMessage.contains($0) }) else {
            return false
        }

        let definitiveMarkers = trustsNodePolicy
            ? EvmSendRejectionMarkers.byteLevel + EvmSendRejectionMarkers.nodePolicy
            : EvmSendRejectionMarkers.byteLevel

        return definitiveMarkers.contains(where: { normalizedMessage.contains($0) })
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
        "gas price too low to replace"
    ]

    static let byteLevel: [String] = [
        "intrinsic gas too low",
        "exceeds block gas limit",
        "higher than max fee per gas",
        "invalid sender",
        "invalid signature",
        "invalid chain id",
        "oversized data"
    ]

    static let nodePolicy: [String] = [
        "underpriced",
        "less than block base fee",
        "exceeds the configured cap",
        "only replay-protected"
    ]
}
