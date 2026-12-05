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
                Text(context.state.stepSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(14)
            .widgetURL(URL(string: "crabagent://task/\(context.attributes.taskID)"))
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
                    .foregroundStyle(context.state.pendingApprovals > 0 ? .orange : .teal)
            } compactTrailing: {
                if context.state.pendingApprovals > 0 {
                    Label("\(context.state.pendingApprovals)", systemImage: "hand.raised.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                } else {
                    Circle()
                        .fill(statusColor(context.state.status))
                        .frame(width: 8, height: 8)
                }
            } minimal: {
                Image(systemName: context.state.pendingApprovals > 0 ? "hand.raised.fill" : "desktopcomputer")
                    .foregroundStyle(context.state.pendingApprovals > 0 ? .orange : .teal)
            }
            .widgetURL(URL(string: "crabagent://task/\(context.attributes.taskID)"))
        }
    }

    private func statusBadge(_ state: DesktopTaskActivityAttributes.ContentState) -> some View {
        Text(statusLabel(state))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(statusColor(state.status).opacity(0.16), in: Capsule())
            .foregroundStyle(statusColor(state.status))
    }

    private func statusLabel(_ state: DesktopTaskActivityAttributes.ContentState) -> String {
        if state.pendingApprovals > 0 || state.status == "waiting_user" { return "等你处理" }
        switch state.status {
        case "in_progress": return "执行中"
        case "done": return "已完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        default: return state.status
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "waiting_user": return .orange
        case "done": return .green
        case "failed": return .red
        default: return .teal
        }
    }
}
