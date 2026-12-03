import Foundation
import Testing

@testable import ProviderKit

@Test("upsert stores the instance, resolves the secret, and reports change")
func upsertAndResolve() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ps-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ProviderStore(directory: dir, keychain: KeychainCredentials(service: "test.\(UUID().uuidString)"))
    final class Flag: @unchecked Sendable { var fired = false }
    let flag = Flag()
    store.onChange = { flag.fired = true }

    let instance = ProviderInstance(displayName: "Go", catalogType: "opencode-go", defaultModel: "deepseek-v4.1-flash")
    let saved = try store.upsert(instance, apiKey: "oc_sk_test_123")
    #expect(store.all.count == 1)
    #expect(store.defaultInstance?.id == instance.id)
    #expect(store.hasSecret(saved))
    #expect(store.secret(for: saved) == "oc_sk_test_123")
    #expect(flag.fired)

    // Reopen from disk: the instance is back, and the key still resolves
    // because the credentialRef is persisted (not the secret).
}

@Test("instances persist across reopen and secrets stay out of the JSON file")
func persistsWithoutSecrets() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ps-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let service = "test.\(UUID().uuidString)"
    let keychain = KeychainCredentials(service: service)
    let store = ProviderStore(directory: dir, keychain: keychain)
    let instance = ProviderInstance(displayName: "Go", catalogType: "opencode-go", defaultModel: "m")
    _ = try store.upsert(instance, apiKey: "oc_sk_secret_value")
    let json = try String(contentsOf: dir.appendingPathComponent("providers.json"), encoding: .utf8)
    #expect(!json.contains("oc_sk_secret_value"), "secret must never be in the JSON file")
    #expect(json.contains("credentialRef"))

    let reopened = ProviderStore(directory: dir, keychain: KeychainCredentials(service: service))
    #expect(reopened.all.count == 1)
    #expect(reopened.secret(for: reopened.all[0]) == "oc_sk_secret_value")
}
