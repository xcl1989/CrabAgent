import Foundation
import Observation

/// What the user calls their assistant ("助理", "小蟹", anything). Used by
/// the widget and by the Shortcuts-app instructions; the system never needs
/// it — Siri triggers on the user's own shortcut phrase, the app only
/// receives text.
@MainActor
@Observable
final class AssistantIdentity {
    static let defaultsKey = "assistantName"
    static let groupID = "group.com.crabagent.ios"
    static let maxLength = 12

    private let defaults: UserDefaults
    private(set) var name: String

    init(defaults: UserDefaults? = nil) {
        // Prefer the shared container so the widget reads the same value;
        // fall back to standard when the group is unavailable (unsigned
        // simulator builds).
        self.defaults = defaults ?? UserDefaults(suiteName: Self.groupID) ?? .standard
        let stored = self.defaults.string(forKey: Self.defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = stored.isEmpty ? "助理" : stored
    }

    var isValid: Bool { !cleaned.isEmpty && cleaned.count <= Self.maxLength }

    private var cleaned: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func update(to newValue: String) -> Bool {
        name = newValue
        return save()
    }

    func save() -> Bool {
        let value = cleaned
        guard !value.isEmpty, value.count <= Self.maxLength, value.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        name = value
        defaults.set(value, forKey: Self.defaultsKey)
        return true
    }
}
