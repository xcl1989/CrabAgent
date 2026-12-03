import AgentCore
import SwiftUI

/// Per-kind switches and the event lead time. Each switch is also where the
/// system notification permission is requested (explicit user action only).
struct SuggestionSettingsSection: View {
    @Environment(SuggestionCenter.self) private var center
    let schedule: SystemSchedule
    @State private var deniedHint = false

    var body: some View {
        Section {
            ForEach(Suggestion.Kind.allCases) { kind in
                Toggle(isOn: Binding(get: { center.preferences.isEnabled(kind) }, set: { on in
                    if on, kind.notifies, center.authorization == .denied {
                        deniedHint = true
                        return
                    }
                    Task {
                        if on, kind.notifies, center.authorization == .notDetermined {
                            _ = await center.requestNotificationAccess()
                        }
                        center.setEnabled(kind, on)
                    }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                        Text(detail(kind)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .disabled(kind == .event && schedule.mode != .detailed)
                .accessibilityIdentifier("suggestion-toggle-\(kind.rawValue)")
            }
            if center.preferences.isEnabled(.event) {
                Picker("提前提醒", selection: Binding(get: { center.preferences.eventLeadMinutes }, set: { center.setLeadMinutes($0) })) {
                    Text("10 分钟").tag(10)
                    Text("30 分钟").tag(30)
                    Text("1 小时").tag(60)
                }
            }
            if deniedHint {
                Button("通知权限已关闭，去系统设置开启") { openAppSettings() }
                    .font(.footnote)
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["UITEST_LOCAL_STORE"] != nil {
                Text(center.debugStatus + " upcoming=" + schedule.upcoming.map(\.title).joined(separator: "|"))
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("suggestion-debug-status")
            }
            #endif
            if center.authorization == .authorized {
                Text("通知由系统在到点时投递，App 不需要在运行。").font(.caption2).foregroundStyle(.secondary)
            }
        } header: { Text("主动提醒") } footer: {
            Text("只基于你本机的日程、跟进和待确认记忆，不会猜测。跟进和记忆只在「今天」显示，不发系统通知。日程提醒需要「日历显示」处于本机显示详情。")
        }
        .onChange(of: center.authorization) { _, status in if status != .denied { deniedHint = false } }
    }

    private func detail(_ kind: Suggestion.Kind) -> String {
        switch kind {
        case .event: schedule.mode == .detailed ? "开始前发一条系统通知" : "需先把日历显示设为「本机显示详情」"
        case .followUp: "超过一天没动的跟进事项，在「今天」显示"
        case .memoryInbox: "待确认记忆达到 3 条时，在「今天」显示"
        }
    }
}
