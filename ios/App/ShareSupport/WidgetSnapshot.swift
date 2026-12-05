import Foundation

/// App Group snapshot shared between the main CrabAgent app and the Widget
/// extension (upgrade design Phase 3.4). Carries ONLY safe, non-sensitive
/// projection fields (open todo titles & desktop counts) — never chat bodies,
/// personal memories, or calendar details.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public struct TodoItem: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let dueAt: Date?
        public init(id: String, title: String, dueAt: Date? = nil) {
            self.id = id
            self.title = title
            self.dueAt = dueAt
        }
    }

    public var todos: [TodoItem]
    public var desktopName: String?
    public var desktopOnline: Bool
    public var openDesktopTasks: Int
    public var pendingApprovals: Int
    public var updatedAt: Date

    public init(
        todos: [TodoItem] = [],
        desktopName: String? = nil,
        desktopOnline: Bool = false,
        openDesktopTasks: Int = 0,
        pendingApprovals: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.todos = todos
        self.desktopName = desktopName
        self.desktopOnline = desktopOnline
        self.openDesktopTasks = openDesktopTasks
        self.pendingApprovals = pendingApprovals
        self.updatedAt = updatedAt
    }
}

public enum WidgetSnapshotStore {
    public static let suiteName = "group.com.crabagent.ios"
    private static let snapshotKey = "widget_snapshot_v1"
    private static let completedQueueKey = "widget_completed_todos_v1"

    public static func load() -> WidgetSnapshot {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = defaults.data(forKey: snapshotKey),
              let decoded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return decoded
    }

    public static func save(_ snapshot: WidgetSnapshot) {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: snapshotKey)
    }

    /// Called by an interactive Widget AppIntent when the user checks off a
    /// todo right on the Home Screen.
    public static func markCompletedFromWidget(todoID: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        var queued = defaults.stringArray(forKey: completedQueueKey) ?? []
        if !queued.contains(todoID) {
            queued.append(todoID)
            defaults.set(queued, forKey: completedQueueKey)
        }
        var current = load()
        current.todos.removeAll { $0.id == todoID }
        current.updatedAt = Date()
        save(current)
    }

    /// Drained by the main app on foreground activation so `WorkStore` commits
    /// every completion tapped in the widget.
    public static func drainWidgetCompletions() -> [String] {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return [] }
        let queued = defaults.stringArray(forKey: completedQueueKey) ?? []
        if !queued.isEmpty { defaults.removeObject(forKey: completedQueueKey) }
        return queued
    }
}
