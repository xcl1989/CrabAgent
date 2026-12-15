import ActivityKit
import SwiftUI
import WidgetKit

/// Lock Screen & Dynamic Island presentation for an active desktop task
/// (upgrade design Phase 2.4).
struct DesktopTaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DesktopTaskActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(context.attributes.desktopName, systemImage: "desktopcomputer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    statusBadge(context.state)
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
                    Text(context.state.updatedAt, style: .time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .widgetURL(Self.taskURL(attributes: context.attributes))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.desktopName, systemImage: "desktopcomputer")
                        .font(.caption2.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    statusBadge(context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.taskTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(context.state.stepSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "desktopcomputer")
                    .foregroundStyle(statusColor(context.state))
            } compactTrailing: {
                if context.state.pendingApprovals > 0 {
                    Label("\(context.state.pendingApprovals)", systemImage: "hand.raised.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                } else {
                    Circle()
                        .fill(statusColor(context.state))
                        .frame(width: 8, height: 8)
                }
            } minimal: {
                Image(systemName: context.state.pendingApprovals > 0 ? "hand.raised.fill" : "desktopcomputer")
                    .foregroundStyle(statusColor(context.state))
            }
            .widgetURL(Self.taskURL(attributes: context.attributes))
        }
    }

    private static func taskURL(attributes: DesktopTaskActivityAttributes) -> URL? {
        var components = URLComponents()
        components.scheme = "crabagent"
        components.host = "task"
        components.path = "/\(attributes.taskID)"
        if let host = attributes.desktopHost, !host.isEmpty {
            components.queryItems = [URLQueryItem(name: "desktop", value: host)]
        }
        return components.url
    }

    private func statusBadge(_ state: DesktopTaskActivityAttributes.ContentState) -> some View {
        let color = statusColor(state)
        return Text(statusLabel(state))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func statusLabel(_ state: DesktopTaskActivityAttributes.ContentState) -> String {
        if state.pendingApprovals > 0 || state.status == "waiting_user" { return "等你处理" }
        switch state.status {
        case "pending": return "排队中"
        case "in_progress": return "执行中"
        case "done": return "已完成"
        case "partial": return "部分完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        default: return state.status
        }
    }

    private func statusColor(_ state: DesktopTaskActivityAttributes.ContentState) -> Color {
        if state.pendingApprovals > 0 || state.status == "waiting_user" { return .orange }
        switch state.status {
        case "pending", "cancelled": return .secondary
        case "done": return .green
        case "partial": return .orange
        case "failed": return .red
        default: return .teal
        }
    }
}
