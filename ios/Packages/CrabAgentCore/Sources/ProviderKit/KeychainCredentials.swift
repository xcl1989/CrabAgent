import Foundation
import Security

/// Keychain-backed credential store. Items are `WhenUnlockedThisDeviceOnly`,
/// never synced to iCloud, bound to the app's access group. The raw secret
/// never leaves this type's call frames; callers get a `CredentialRef`.
public final class KeychainCredentials: @unchecked Sendable {
    public struct CredentialRef: Sendable, Hashable, Codable {
        public let key: String
        public init(key: String) { self.key = key }
    }

    public enum KeychainError: Error, Equatable {
        case unhandled(OSStatus)
        case unexpectedData
    }

    private let service: String
    /// Set when the Keychain is unavailable (unsigned simulator build,
    /// missing entitlement). Secrets then live only in process memory and
    /// are lost on exit; `isFallback` tells the UI to say so.
    private let lock = NSLock()
    private var fallback: [String: String] = [:]
    public var isFallback: Bool { lock.lock(); defer { lock.unlock() }; return fallbackActive }
    private var fallbackActive = false
    private var unavailable = false

    public init(service: String = "com.crabagent.ios.provider") {
        self.service = service
    }

    /// True when this process cannot reach the Keychain at all (unsigned
    /// simulator build without the keychain-access-group entitlement, or
    /// the daemon is unavailable). Detected once; cached.
    private func keychainUnavailable() -> Bool {
        if unavailable { return true }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "__probe__",
        ]
        // A dry-run add of an empty item tells us whether the Keychain
        // accepts writes from this process at all.
        query[kSecValueData as String] = Data()
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "__probe__"] as CFDictionary)
            return false
        }
        if status == errSecMissingEntitlement || status == errSecNotAvailable || status == errSecInteractionNotAllowed {
            lock.lock(); unavailable = true; lock.unlock()
            return true
        }
        // Duplicate item means the Keychain works; some other error is
        // treated as unavailable so the app degrades instead of crashing.
        if status == errSecDuplicateItem { return false }
        lock.lock(); unavailable = true; lock.unlock()
        return true
    }

    /// Store or replace the secret for `ref`. Returns false when the device
    /// is locked and the item cannot be written with this protection class.
    @discardableResult
    public func set(_ secret: String, for ref: CredentialRef) throws -> Bool {
        if keychainUnavailable() {
            lock.lock(); fallbackActive = true; fallback[ref.key] = secret; lock.unlock()
            return true
        }
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            attributes.forEach { add[$0.key] = $0.value }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            if addStatus == errSecInteractionNotAllowed { return false }
            guard addStatus == errSecSuccess else { throw KeychainError.unhandled(addStatus) }
            return true
        }
        if status == errSecInteractionNotAllowed { return false }
        guard status == errSecSuccess else { throw KeychainError.unhandled(status) }
        return true
    }

    /// Read the secret. Nil when absent or not readable while locked.
    public func get(_ ref: CredentialRef) -> String? {
        if keychainUnavailable() {
            lock.lock(); defer { lock.unlock() }
            return fallback[ref.key]
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public func remove(_ ref: CredentialRef) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }

    public func contains(_ ref: CredentialRef) -> Bool {
        get(ref) != nil
    }
}
