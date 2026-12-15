import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Interactive Todo Completion Intent (iOS 17+)

struct CompleteTodoWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "完成待办"
    static let description = IntentDescription("直接在桌面小组件上勾选完成一条 CrabAgent 待办。")

    @Parameter(title: "待办 ID")
    var todoID: String

    init() { self.todoID = "" }
    init(todoID: String) { self.todoID = todoID }

    func perform() async throws -> some IntentResult {
        if !todoID.isEmpty {
            WidgetSnapshotStore.markCompletedFromWidget(todoID: todoID)
            WidgetCenter.shared.reloadTimelines(ofKind: "com.crabagent.ios.todos")
        }
        return .result()
    }
}

// MARK: - Interactive Today Todos Widget

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        .init(date: .now, snapshot: WidgetSnapshot(todos: [
            .init(id: "sample-1", title: "跟进 Q1 方案"),
            .init(id: "sample-2", title: "确认合同条款"),
        ], desktopName: "MacBook Pro", desktopOnline: true, openDesktopTasks: 1, pendingApprovals: 1))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(.init(date: .now, snapshot: WidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: .now, snapshot: WidgetSnapshotStore.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(900))))
    }
}

struct TodoWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var limit: Int { family == .systemLarge ? 6 : 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("继续处理", systemImage: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                Spacer()
                Link(destination: URL(string: "crabagent://voice")!) {
                    Label("速记", systemImage: "waveform.badge.mic")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.teal.opacity(0.15), in: Capsule())
                        .foregroundStyle(.teal)
                }
            }
            if entry.snapshot.todos.isEmpty {
                Spacer()
                Text("今天没有未完成待办")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ForEach(entry.snapshot.todos.prefix(limit)) { item in
                    HStack(spacing: 6) {
                        Button(intent: CompleteTodoWidgetIntent(todoID: item.id)) {
                            Image(systemName: "circle")
                                .font(.body)
                                .foregroundStyle(.teal)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Text(item.title)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let due = item.dueAt {
                            if due < .now {
                                HStack(spacing: 2) {
                                    Text("已逾期")
                                    Text(due, style: .relative)
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.red)
                                .lineLimit(1)
                            } else {
                                Text(due, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                if entry.snapshot.todos.count > limit {
                    Text("还有 \(entry.snapshot.todos.count - limit) 项未显示")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .containerBackground(.background, for: .widget)
        .widgetURL(URL(string: "crabagent://today")!)
    }
}

struct TodoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.crabagent.ios.todos", provider: SnapshotProvider()) { entry in
            TodoWidgetView(entry: entry)
        }
        .configurationDisplayName("今日待办")
        .description("直接勾选待办，或一键开始语音速记。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - Desktop Commander Status Widget

struct DesktopStatusWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var isPaired: Bool {
        if let name = entry.snapshot.desktopName, !name.isEmpty { return true }
        return false
    }

    private var dotColor: Color {
        if !isPaired { return .secondary }
        return entry.snapshot.desktopOnline ? .green : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "desktopcomputer")
                    .foregroundStyle(isPaired && entry.snapshot.desktopOnline ? .teal : .secondary)
                Spacer()
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
            }
            Text(entry.snapshot.desktopName ?? "未连接 Mac")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if !isPaired {
                Text("点击扫码配对桌面端")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if entry.snapshot.pendingApprovals > 0 {
                Label("\(entry.snapshot.pendingApprovals) 条待审批", systemImage: "hand.raised.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            } else if entry.snapshot.openDesktopTasks > 0 {
                Label("\(entry.snapshot.openDesktopTasks) 个任务进行中", systemImage: "bolt.fill")
                    .font(.caption)
                    .foregroundStyle(.teal)
            } else {
                Text(entry.snapshot.desktopOnline ? "桌面空闲" : "桌面离线 · 点击重试")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if family == .systemMedium, isPaired {
                HStack(spacing: 4) {
                    Text("更新于")
                    Text(entry.snapshot.updatedAt, style: .relative)
                    Text("前")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.background, for: .widget)
        .widgetURL(URL(string: "crabagent://desktop")!)
    }
}

struct DesktopStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.crabagent.ios.desktop", provider: SnapshotProvider()) { entry in
            DesktopStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("桌面指挥台")
        .description("查看 Mac 在线状态、进行中任务和待审批提醒。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - iOS 18 Control Center Widget

@available(iOS 18.0, *)
struct LaunchVoiceNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "打开语音速记"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        // Opening via URL scheme routes RootView directly to VoiceNoteSheet.
        return .result(opensIntent: OpenURLIntent(URL(string: "crabagent://voice")!))
    }
}

@available(iOS 18.0, *)
struct VoiceNoteControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.crabagent.ios.control.voice") {
            ControlWidgetButton(action: LaunchVoiceNoteIntent()) {
                Label("语音速记", systemImage: "waveform.badge.mic")
            }
        }
        .displayName("CrabAgent 语音速记")
        .description("从控制中心、锁屏或操作按钮一键开始语音速记。")
    }
}

@available(iOS 18.0, *)
struct LaunchAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "打开助理"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        return .result(opensIntent: OpenURLIntent(URL(string: "crabagent://assistant")!))
    }
}

@available(iOS 18.0, *)
struct AssistantControlWidget: ControlWidget {
    private static func assistantName() -> String {
        let defaults = UserDefaults(suiteName: "group.com.crabagent.ios")
        let n = defaults?.string(forKey: "assistantName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? "助理" : n
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.crabagent.ios.control.assistant") {
            ControlWidgetButton(action: LaunchAssistantIntent()) {
                Label(Self.assistantName(), systemImage: "sparkles")
            }
        }
        .displayName("找助理")
        .description("从控制中心、锁屏或操作按钮一键打开助理开始对话。")
    }
}

@available(iOS 18.0, *)
struct LaunchScannerIntent: AppIntent {
    static let title: LocalizedStringResource = "扫描文稿"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        return .result(opensIntent: OpenURLIntent(URL(string: "crabagent://scan")!))
    }
}

@available(iOS 18.0, *)
struct ScanDocumentControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.crabagent.ios.control.scan") {
            ControlWidgetButton(action: LaunchScannerIntent()) {
                Label("扫描文稿", systemImage: "doc.viewfinder")
            }
        }
        .displayName("CrabAgent 扫描文稿")
        .description("从控制中心、锁屏或操作按钮一键拍摄纸质文档并识别总结。")
    }
}
