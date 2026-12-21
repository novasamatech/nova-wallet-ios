import Foundation
import Keystore_iOS
import NovaAuth

struct ExchangerOrderKeyStore {
    private static let mutex = NSLock()

    private let keystore: KeystoreProtocol
    private let settings: SettingsManagerProtocol

    init(keystore: KeystoreProtocol, settings: SettingsManagerProtocol) {
        self.keystore = keystore
        self.settings = settings
    }

    func save(_ key: String, for orderId: String, origin: NovaAuthOrigin) throws {
        let credential = Credential(origin: origin, key: key)

        guard ExchangerApi.isValidOrderId(orderId), credential.isValid else {
            throw ExchangerApiError.orderMayExist
        }

        let digest = Data(orderId.utf8).sha256()
        let tag = KeystoreTagV2.exchangerOrderKey(forDigest: digest)

        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        try keystore.addKey(JSONEncoder().encode(credential), with: tag)

        var pending = settings.pendingExchangerOrderKeyRemovals
        if pending.remove(digest) != nil {
            settings.pendingExchangerOrderKeyRemovals = pending
        }
    }

    func key(for orderId: String, origin: NovaAuthOrigin) throws -> String {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        let pending = settings.pendingExchangerOrderKeyRemovals
        if !pending.isEmpty, pending.contains(Data(orderId.utf8).sha256()) {
            throw ExchangerApiError.orderNotFound
        }

        do {
            let data = try keystore.fetchKey(for: KeystoreTagV2.exchangerOrderKey(for: orderId))
            let credential = try JSONDecoder().decode(Credential.self, from: data)

            guard credential.origin == origin, credential.isValid else {
                throw ExchangerApiError.orderNotFound
            }

            return credential.key
        } catch KeystoreError.noKeyFound {
            throw ExchangerApiError.orderNotFound
        }
    }

    func retryPendingRemovals() {
        removeKeys(for: [])
    }

    func removeKeys(for orderIds: [String]) {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        let pending = settings.pendingExchangerOrderKeyRemovals
        let digests = pending.union(orderIds.map { Data($0.utf8).sha256() })
        let failed = digests.filter { digest in
            do {
                try keystore.deleteKey(for: KeystoreTagV2.exchangerOrderKey(forDigest: digest))
                return false
            } catch KeystoreError.noKeyFound {
                return false
            } catch {
                return true
            }
        }

        if failed != pending {
            settings.pendingExchangerOrderKeyRemovals = failed
        }
    }
}

private extension ExchangerOrderKeyStore {
    struct Credential: Codable, CustomStringConvertible {
        let origin: NovaAuthOrigin
        let key: String

        var description: String { "OrderCredential" }

        var isValid: Bool {
            key.range(of: #"^k[1-9][0-9]?_[A-Za-z0-9_-]{22}\z"#, options: .regularExpression) != nil
        }
    }
}

private extension SettingsManagerProtocol {
    var pendingExchangerOrderKeyRemovals: Set<Data> {
        get {
            value(of: Set<Data>.self, for: SettingsKey.pendingExchangerOrderKeyRemovals.rawValue) ?? []
        }
        set {
            set(value: newValue, for: SettingsKey.pendingExchangerOrderKeyRemovals.rawValue)
        }
    }
}
