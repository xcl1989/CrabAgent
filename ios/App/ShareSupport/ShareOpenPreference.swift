import Foundation

/// "After saving a share, open the main app" preference. Lives in the
/// App Group so the share extension reads the same value the Settings
/// toggle wrote. Default off: Apple's share-sheet contract is that the
/// user stays in the app they were in.
enum ShareOpenPreference {
    static let key = "openAppAfterShare"
    static let groupID = "group.com.crabagent.ios"
    static let scheme = "crabagent://share-inbox"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: groupID) ?? .standard
    }

    static var enabled: Bool {
        defaults.bool(forKey: key)
    }

    static func set(_ on: Bool) {
        defaults.set(on, forKey: key)
    }
}
