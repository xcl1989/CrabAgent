import Foundation
import Observation

/// Manages user trust preferences for on-device skill scripts (`run_skill_script`).
///
/// Default policy: ask once inline per untrusted skill, letting the user either
/// run once or permanently trust that skill. Users can also flip a global
/// auto-run switch in "我的 → 我的技能".
@MainActor
@Observable
final class SkillScriptTrustStore {
    private let defaults: UserDefaults
    private static let autoRunAllKey = "skillScripts.autoRunAll"
    private static let trustedSkillsKey = "skillScripts.trustedSkills"

    private(set) var autoRunAll: Bool
    private(set) var trustedSkills: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.autoRunAll = defaults.bool(forKey: Self.autoRunAllKey)
        let saved = defaults.stringArray(forKey: Self.trustedSkillsKey) ?? []
        self.trustedSkills = Set(saved.filter { !$0.isEmpty })
    }

    func isTrusted(skillName: String) -> Bool {
        trustedSkills.contains(skillName)
    }

    /// Whether a script belonging to `skillName` may run without asking.
    func isAutoApproved(skillName: String?) -> Bool {
        if autoRunAll { return true }
        guard let skillName, !skillName.isEmpty else { return false }
        return trustedSkills.contains(skillName)
    }

    func setAutoRunAll(_ enabled: Bool) {
        guard autoRunAll != enabled else { return }
        autoRunAll = enabled
        defaults.set(enabled, forKey: Self.autoRunAllKey)
    }

    func setTrusted(_ trusted: Bool, for skillName: String) {
        let trimmed = skillName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trusted {
            trustedSkills.insert(trimmed)
        } else {
            trustedSkills.remove(trimmed)
        }
        persistTrustedSkills()
    }

    var sortedTrustedSkills: [String] {
        trustedSkills.sorted()
    }

    func removeTrust(for skillName: String) {
        guard trustedSkills.remove(skillName) != nil else { return }
        persistTrustedSkills()
    }

    func clearAllTrusted() {
        guard !trustedSkills.isEmpty else { return }
        trustedSkills.removeAll()
        persistTrustedSkills()
    }

    private func persistTrustedSkills() {
        defaults.set(Array(trustedSkills).sorted(), forKey: Self.trustedSkillsKey)
    }
}
