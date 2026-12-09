import Foundation
import Observation
import WidgetKit

/// What the user calls their assistant ("助理", "小蟹", anything). Used by
/// the chat empty state, the widget, the Control Center button, and the
/// Siri/Shortcuts guide.
@MainActor
@Observable
final class AssistantIdentity {
    static let defaultsKey = "assistantName"
    static let groupID = "group.com.crabagent.ios"
    static let maxLength = 12
    static let widgetKind = "com.crabagent.ios.assistant"
    static let controlKind = "com.crabagent.ios.control.assistant"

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

    var isValid: Bool { Self.isValidName(name) }

    static func isValidName(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value.count <= maxLength && value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    func update(to newValue: String) -> Bool {
        let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(value) else { return false }
        name = value
        defaults.set(value, forKey: Self.defaultsKey)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        ControlCenter.shared.reloadControls(ofKind: Self.controlKind)
        return true
    }

    func save() -> Bool {
        update(to: name)
    }
}
