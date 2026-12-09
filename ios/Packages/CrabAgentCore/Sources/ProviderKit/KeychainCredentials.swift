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

    private enum Availability {
        case unknown
        case available
        case unavailable
    }

    private let service: String
    /// Set when the Keychain is unavailable (unsigned simulator build,
    /// missing entitlement). Secrets then live only in process memory and
    /// are lost on exit; `isFallback` tells the UI to say so.
    private let lock = NSLock()
    private var fallback: [String: String] = [:]
    public var isFallback: Bool { lock.lock(); defer { lock.unlock() }; return fallbackActive }
    private var fallbackActive = false
    private var availability: Availability = .unknown

    public init(service: String = "com.crabagent.ios.provider") {
        self.service = service
    }

    /// Probes write availability at most once when unknown. Transient device
    /// lock (`errSecInteractionNotAllowed`) is never cached as permanent
    /// unavailability so unlocking immediately restores Keychain access.
    private func probeWriteAvailability() -> Availability {
        lock.lock()
        let cached = availability
        lock.unlock()
        if cached != .unknown { return cached }

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "__probe__",
        ]
        query[kSecValueData as String] = Data()
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "__probe__",
            ] as CFDictionary)
            lock.lock(); availability = .available; lock.unlock()
            return .available
        }
        if status == errSecDuplicateItem {
            lock.lock(); availability = .available; lock.unlock()
            return .available
        }
        if status == errSecInteractionNotAllowed {
            // Transient lock: do not latch `.unavailable`.
            return .unknown
        }
        lock.lock(); availability = .unavailable; lock.unlock()
        return .unavailable
    }

    /// Store or replace the secret for `ref`. Returns false when the device
    /// is locked and the item cannot be written with this protection class.
    @discardableResult
    public func set(_ secret: String, for ref: CredentialRef) throws -> Bool {
        switch probeWriteAvailability() {
        case .unavailable:
            lock.lock(); fallbackActive = true; fallback[ref.key] = secret; lock.unlock()
            return true
        case .unknown:
            // Device locked during initial probe.
            return false
        case .available:
            break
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

    /// Read outcome distinguishing an absent item from a transient device lock.
    internal enum PresenceCheck: Sendable, Equatable {
        case present
        case missing
        case locked
    }

    /// Read the secret. Nil when absent or not readable while locked.
    public func get(_ ref: CredentialRef) -> String? {
        lock.lock()
        let cached = availability
        if cached == .unavailable {
            let secret = fallback[ref.key]
            lock.unlock()
            return secret
        }
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            if cached == .unknown {
                lock.lock(); availability = .available; lock.unlock()
            }
            return String(data: data, encoding: .utf8)
        }
        if status == errSecItemNotFound {
            if cached == .unknown {
                lock.lock(); availability = .available; lock.unlock()
            }
            return nil
        }
        if status == errSecInteractionNotAllowed {
            // Transient lock — never switch to RAM fallback.
            return nil
        }
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            lock.lock()
            availability = .unavailable
            let secret = fallback[ref.key]
            lock.unlock()
            return secret
        }
        return nil
    }

    internal func checkPresence(_ ref: CredentialRef) -> PresenceCheck {
        lock.lock()
        let cached = availability
        if cached == .unavailable {
            let exists = fallback[ref.key] != nil
            lock.unlock()
            return exists ? .present : .missing
        }
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            if cached == .unknown { lock.lock(); availability = .available; lock.unlock() }
            return .present
        case errSecItemNotFound:
            if cached == .unknown { lock.lock(); availability = .available; lock.unlock() }
            return .missing
        case errSecInteractionNotAllowed:
            return .locked
        case errSecMissingEntitlement, errSecNotAvailable:
            lock.lock()
            availability = .unavailable
            let exists = fallback[ref.key] != nil
            lock.unlock()
            return exists ? .present : .missing
        default:
            return .missing
        }
    }

    @discardableResult
    public func remove(_ ref: CredentialRef) -> Bool {
        lock.lock()
        let removedFallback = fallback.removeValue(forKey: ref.key) != nil
        let isUnavail = availability == .unavailable
        lock.unlock()
        if isUnavail { return removedFallback }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref.key,
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess || removedFallback
    }

    public func contains(_ ref: CredentialRef) -> Bool {
        checkPresence(ref) == .present
    }
}
