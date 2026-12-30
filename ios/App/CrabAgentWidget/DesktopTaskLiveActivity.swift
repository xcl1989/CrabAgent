import ActivityKit
import SwiftUI
import WidgetKit

/// Lock Screen & Dynamic Island presentation for local phone assistant runs,
/// remote desktop sessions, and remote desktop tasks.
struct DesktopTaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DesktopTaskActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label(context.attributes.desktopName, systemImage: context.attributes.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(context.attributes.kind == .assistant ? Color.teal : Color.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isRunning(context.state) {
                        Text(context.attributes.startedAt, style: .timer)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    statusBadge(context.state, kind: context.attributes.kind)
                }
                Text(context.attributes.taskTitle)
                    .font(.headline)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(context.state.stepSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if !isRunning(context.state) {
                        Text(context.state.updatedAt, style: .time)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(14)
            .widgetURL(Self.targetURL(attributes: context.attributes))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.desktopName, systemImage: context.attributes.iconName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(context.attributes.kind == .assistant ? Color.teal : Color.primary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    statusBadge(context.state, kind: context.attributes.kind)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(context.attributes.taskTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if isRunning(context.state) {
                                Text(context.attributes.startedAt, style: .timer)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(context.state.stepSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.attributes.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor(context.state))
            } compactTrailing: {
                if needsAttention(context.state) {
                    Label("\(max(1, context.state.pendingApprovals))", systemImage: "hand.raised.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                } else if isRunning(context.state) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(statusColor(context.state))
                        .frame(maxWidth: 42, alignment: .trailing)
                } else if context.state.status == "done" {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if context.state.status == "failed" {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Circle()
                        .fill(statusColor(context.state))
                        .frame(width: 8, height: 8)
                }
            } minimal: {
                Image(systemName: needsAttention(context.state) ? "hand.raised.fill" : context.attributes.iconName)
                    .foregroundStyle(statusColor(context.state))
            }
            .widgetURL(Self.targetURL(attributes: context.attributes))
        }
    }

    private static func targetURL(attributes: DesktopTaskActivityAttributes) -> URL? {
        var components = URLComponents()
        components.scheme = "crabagent"
        switch attributes.kind {
        case .assistant:
            if let convID = attributes.conversationID, !convID.isEmpty {
                components.host = "chat"
                components.path = "/\(convID)"
            } else {
                components.host = "assistant"
            }
        case .desktopSession:
            components.host = "session"
            if let sid = attributes.sessionID, !sid.isEmpty {
                components.path = "/\(sid)"
            }
            if let host = attributes.desktopHost, !host.isEmpty {
                components.queryItems = [URLQueryItem(name: "desktop", value: host)]
            }
        case .desktopTask:
            components.host = "task"
            components.path = "/\(attributes.taskID)"
            if let host = attributes.desktopHost, !host.isEmpty {
                components.queryItems = [URLQueryItem(name: "desktop", value: host)]
            }
        }
        return components.url
    }

    private func needsAttention(_ state: DesktopTaskActivityAttributes.ContentState) -> Bool {
        state.pendingApprovals > 0 || state.status == "waiting_user"
    }

    private func isRunning(_ state: DesktopTaskActivityAttributes.ContentState) -> Bool {
        ["pending", "thinking", "tool", "in_progress"].contains(state.status)
    }

    private func statusBadge(
        _ state: DesktopTaskActivityAttributes.ContentState,
        kind: DesktopTaskActivityAttributes.Kind
    ) -> some View {
        let color = statusColor(state)
        return Text(statusLabel(state, kind: kind))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func statusLabel(
        _ state: DesktopTaskActivityAttributes.ContentState,
        kind: DesktopTaskActivityAttributes.Kind
    ) -> String {
        if needsAttention(state) {
            return kind == .assistant ? "等你确认" : "等你处理"
        }
        switch state.status {
        case "pending": return "排队中"
        case "thinking": return "思考中"
        case "tool": return "调用工具"
        case "in_progress": return kind == .assistant ? "回复中" : "执行中"
        case "done": return kind == .assistant ? "已回复" : "已完成"
        case "partial": return "部分完成"
        case "failed": return "出错了"
        case "cancelled": return "已停止"
        default: return state.status
        }
    }

    private func statusColor(_ state: DesktopTaskActivityAttributes.ContentState) -> Color {
        if needsAttention(state) { return .orange }
        switch state.status {
        case "pending", "cancelled": return .secondary
        case "done": return .green
        case "partial": return .orange
        case "failed": return .red
        case "thinking": return .indigo
        default: return .teal
        }
    }
}
