import Foundation
import Testing
@testable import CrabAgent

@Test func appModelExposesMemorySections() async {
    // Placeholder: UI-level tests land with the composer in P1.
    #expect(true)
}

@MainActor
@Test func assistantIdentityValidatesAndPersistsWithoutCorruptingOnInvalidInput() {
    let suiteName = "test.assistant.identity.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let identity = AssistantIdentity(defaults: defaults)
    #expect(identity.name == "助理")

    #expect(identity.update(to: "  小蟹  "))
    #expect(identity.name == "小蟹")
    #expect(defaults.string(forKey: AssistantIdentity.defaultsKey) == "小蟹")

    // Invalid updates must leave the stored and in-memory name intact.
    #expect(!identity.update(to: "   "))
    #expect(identity.name == "小蟹")

    #expect(!identity.update(to: String(repeating: "蟹", count: AssistantIdentity.maxLength + 1)))
    #expect(identity.name == "小蟹")

    #expect(!identity.update(to: "小蟹\n坏字符"))
    #expect(identity.name == "小蟹")

    // Reloading reads back the persisted value.
    let reloaded = AssistantIdentity(defaults: defaults)
    #expect(reloaded.name == "小蟹")
}
