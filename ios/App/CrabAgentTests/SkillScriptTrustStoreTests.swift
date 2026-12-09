import AgentCore
import Foundation
import Testing
@testable import CrabAgent

@Suite("Skill script trust store and inline approval helpers")
struct SkillScriptTrustStoreTests {
    @Test("Defaults to untrusted, persists per-skill trust and global switch")
    @MainActor
    func trustPersistence() {
        let suite = "skill-trust-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SkillScriptTrustStore(defaults: defaults)
        #expect(!store.autoRunAll)
        #expect(!store.isAutoApproved(skillName: "weekly-report"))
        #expect(!store.isAutoApproved(skillName: nil))

        store.setTrusted(true, for: "weekly-report")
        #expect(store.isTrusted(skillName: "weekly-report"))
        #expect(store.isAutoApproved(skillName: "weekly-report"))
        #expect(!store.isAutoApproved(skillName: "other-skill"))

        let reopened = SkillScriptTrustStore(defaults: defaults)
        #expect(reopened.isTrusted(skillName: "weekly-report"))
        #expect(reopened.isAutoApproved(skillName: "weekly-report"))

        reopened.removeTrust(for: "weekly-report")
        #expect(!reopened.isAutoApproved(skillName: "weekly-report"))

        reopened.setAutoRunAll(true)
        #expect(reopened.isAutoApproved(skillName: "any-skill"))
        #expect(reopened.isAutoApproved(skillName: nil))

        let reopenedAgain = SkillScriptTrustStore(defaults: defaults)
        #expect(reopenedAgain.autoRunAll)
        #expect(reopenedAgain.isAutoApproved(skillName: "brand-new"))

        reopenedAgain.setAutoRunAll(false)
        reopenedAgain.setTrusted(true, for: "skill-b")
        reopenedAgain.setTrusted(true, for: "skill-a")
        #expect(reopenedAgain.sortedTrustedSkills == ["skill-a", "skill-b"])
        reopenedAgain.clearAllTrusted()
        #expect(reopenedAgain.sortedTrustedSkills.isEmpty)
        #expect(!SkillScriptTrustStore(defaults: defaults).isTrusted(skillName: "skill-a"))
    }

    @Test("RunCoordinator extracts skill name from script IDs")
    func scriptIDParsing() {
        #expect(RunCoordinator.skillName(fromScriptID: "weekly-report:scripts/build.py") == "weekly-report")
        #expect(RunCoordinator.skillName(fromScriptID: "a:b:c") == "a")
        #expect(RunCoordinator.skillName(fromScriptID: ":scripts/x.py") == nil)
        #expect(RunCoordinator.skillName(fromScriptID: "no-colon.py") == nil)
    }
}
