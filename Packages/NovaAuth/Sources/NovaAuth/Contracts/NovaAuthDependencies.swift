import Foundation
import SDKLogger

struct NovaAuthDependencies {
    let appAttest: NovaAuthAppAttestProtocol
    let identityStore: NovaAuthIdentityStoreProtocol
    let tokenStore: NovaAuthTokenStoreProtocol
    let clock: NovaAuthClockProtocol
    let random: NovaAuthRandomProtocol
    let http: NovaAuthHTTPProtocol
    let socket: NovaAuthSocketTransportProtocol
    let ownerQueue: OperationQueue
    let bootstrapQueue: OperationQueue
    let requestQueue: OperationQueue
    let appIdentity: NovaAuthAppIdentity
    let logger: SDKLoggerProtocol?
}
