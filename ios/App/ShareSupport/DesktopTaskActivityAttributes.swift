import ActivityKit
import Foundation

/// Live Activity attributes shared by the main app and the Widget extension
/// (upgrade design Phase 2.4). Tracks a running desktop task on the Lock
/// Screen and Dynamic Island without any background keep-alive hacks.
public struct DesktopTaskActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var status: String          // "in_progress" | "waiting_user" | "done" | "failed" | "cancelled"
        public var stepSummary: String
        public var pendingApprovals: Int
        public var updatedAt: Date

        public init(status: String, stepSummary: String, pendingApprovals: Int = 0, updatedAt: Date = Date()) {
            self.status = status
            self.stepSummary = stepSummary
            self.pendingApprovals = pendingApprovals
            self.updatedAt = updatedAt
        }
    }

    public var desktopName: String
    public var desktopHost: String?
    public var taskID: Int
    public var taskTitle: String

    public init(desktopName: String, desktopHost: String? = nil, taskID: Int, taskTitle: String) {
        self.desktopName = desktopName
        self.desktopHost = desktopHost
        self.taskID = taskID
        self.taskTitle = taskTitle
    }
}
