import Foundation

/// Persists `ProviderInstance`s as JSON in the app container (Application
/// Support). Secrets are in Keychain under `credentialRef`; this file never
/// contains them.
public final class ProviderStore: @unchecked Sendable {
    public static let didChange = Notification.Name("com.crabagent.ios.providers.changed")

    private let url: URL
    private let keychain: KeychainCredentials
    private let lock = NSLock()
    private var instances: [ProviderInstance]
    private var secretPresenceCache: [String: Bool] = [:]
    /// Invoked on the main queue after any change. Set by the UI model.
    public var onChange: (@Sendable () -> Void)?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    public init(directory: URL? = nil, keychain: KeychainCredentials = KeychainCredentials()) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CrabAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.url = dir.appendingPathComponent("providers.json")
        self.keychain = keychain
        if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([ProviderInstance].self, from: data) {
            instances = decoded
        } else {
            instances = []
        }
    }

    public var all: [ProviderInstance] {
        lock.lock(); defer { lock.unlock() }
        return instances
    }

    public func instance(id: String) -> ProviderInstance? { all.first { $0.id == id } }

    public var defaultInstance: ProviderInstance? {
        all.first { $0.enabled } ?? all.first
    }

    /// Promote an existing provider to be the default (first enabled) entry
    /// and optionally update its active model / reasoning effort.
    @discardableResult
    public func setDefault(id: String, model: String? = nil, reasoningEffort: String?? = nil) throws -> ProviderInstance? {
        lock.lock(); defer { lock.unlock() }
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return nil }
        let previous = instances
        var target = instances.remove(at: index)
        target.enabled = true
        if let model, !model.isEmpty { target.defaultModel = model }
        if let effort = reasoningEffort { target.reasoningEffort = effort }
        target.revision += 1
        instances.insert(target, at: 0)
        do {
            try persistLocked()
        } catch {
            instances = previous
            throw error
        }
        notifyChanged()
        return target
    }

    /// Create or update. When `apiKey` is non-nil it is written to Keychain
    /// under a fresh ref (old ref removed) and never kept in memory.
    @discardableResult
    public func upsert(_ instance: ProviderInstance, apiKey: String?) throws -> ProviderInstance {
        lock.lock(); defer { lock.unlock() }
        var next = instance
        if let apiKey, !apiKey.isEmpty {
            let ref = KeychainCredentials.CredentialRef(key: "provider.\(instance.id)")
            guard try keychain.set(apiKey, for: ref) else {
                throw ProviderStoreError.deviceLocked
            }
            if let old = next.credentialRef, old != ref {
                keychain.remove(old)
                secretPresenceCache.removeValue(forKey: old.key)
            }
            secretPresenceCache[ref.key] = true
            next.credentialRef = ref
            next.revision += 1
        } else if next.credentialRef == nil {
            // Keep whatever the caller supplied (may be an existing ref).
        }
        let previous = instances
        if let i = instances.firstIndex(where: { $0.id == instance.id }) {
            instances[i] = next
        } else {
            instances.append(next)
        }
        do {
            try persistLocked()
        } catch {
            // Roll back the in-memory list so callers never observe a
            // provider that is not on disk.
            instances = previous
            if let ref = next.credentialRef, previous.first(where: { $0.id == instance.id })?.credentialRef != ref {
                keychain.remove(ref)
                secretPresenceCache.removeValue(forKey: ref.key)
            }
            throw error
        }
        notifyChanged()
        return next
    }

    public func remove(id: String) {
        lock.lock(); defer { lock.unlock() }
        if let ref = instances.first(where: { $0.id == id })?.credentialRef {
            keychain.remove(ref)
            secretPresenceCache.removeValue(forKey: ref.key)
        }
        instances.removeAll { $0.id == id }
        try? persistLocked()
        notifyChanged()
    }

    /// Resolve the secret for an instance. Nil when absent or the device is
    /// locked; callers must surface "locked" rather than "unauthorized".
    public func secret(for instance: ProviderInstance) -> String? {
        guard let ref = instance.credentialRef else { return nil }
        return keychain.get(ref)
    }

    /// True when the Keychain could not be reached and secrets live in
    /// process memory only (unsigned simulator builds). Surfaced in UI.
    public var keychainFallbackActive: Bool { keychain.isFallback }

    public func hasSecret(_ instance: ProviderInstance) -> Bool {
        guard let ref = instance.credentialRef else { return false }
        lock.lock()
        if let cached = secretPresenceCache[ref.key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        switch keychain.checkPresence(ref) {
        case .present:
            lock.lock(); secretPresenceCache[ref.key] = true; lock.unlock()
            return true
        case .missing:
            lock.lock(); secretPresenceCache[ref.key] = false; lock.unlock()
            return false
        case .locked:
            // Transient lock: do not cache negative presence.
            return false
        }
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        if let onChange { DispatchQueue.main.async { onChange() } }
    }

    private func persistLocked() throws {
        let data = try encoder.encode(instances)
        try data.write(to: url, options: Self.writeOptions)
    }

    /// `.completeFileProtection` is iOS-only; on macOS (tests, CLI) it
    /// fails with "Operation not permitted", which must not be mistaken
    /// for a locked device.
    private static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        [.atomic, .completeFileProtection]
        #else
        [.atomic]
        #endif
    }
}

public enum ProviderStoreError: Error, Equatable {
    case deviceLocked
    case missingSecret
}
