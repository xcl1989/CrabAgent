import ActivityKit
import Foundation

/// Live Activity attributes shared by the main app and the Widget extension.
/// Tracks three kinds of live agent runs on Lock Screen and Dynamic Island:
/// 1. Local phone assistant conversations (`kind == .assistant`)
/// 2. Remote desktop conversations (`kind == .desktopSession`)
/// 3. Remote desktop tasks (`kind == .desktopTask`)
public struct DesktopTaskActivityAttributes: ActivityAttributes, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case assistant
        case desktopSession
        case desktopTask
    }

    public struct ContentState: Codable, Hashable, Sendable {
        /// "thinking" | "tool" | "in_progress" | "waiting_user" | "done" | "partial" | "failed" | "cancelled"
        public var status: String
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

    public var activityKey: String
    public var kind: Kind
    public var desktopName: String
    public var iconName: String
    public var desktopHost: String?
    public var taskID: Int
    public var sessionID: String?
    public var conversationID: String?
    public var taskTitle: String
    public var startedAt: Date

    public init(
        activityKey: String? = nil,
        kind: Kind = .desktopTask,
        desktopName: String,
        iconName: String = "desktopcomputer",
        desktopHost: String? = nil,
        taskID: Int = 0,
        sessionID: String? = nil,
        conversationID: String? = nil,
        taskTitle: String,
        startedAt: Date = Date()
    ) {
        self.kind = kind
        self.desktopName = desktopName
        self.iconName = iconName
        self.desktopHost = desktopHost
        self.taskID = taskID
        self.sessionID = sessionID
        self.conversationID = conversationID
        self.taskTitle = taskTitle
        self.startedAt = startedAt
        if let activityKey, !activityKey.isEmpty {
            self.activityKey = activityKey
        } else {
            switch kind {
            case .assistant:
                self.activityKey = "assistant:\(conversationID ?? "active")"
            case .desktopSession:
                self.activityKey = "session:\(desktopHost ?? ""):\(sessionID ?? "")"
            case .desktopTask:
                self.activityKey = "task:\(taskID)"
            }
        }
    }
}
