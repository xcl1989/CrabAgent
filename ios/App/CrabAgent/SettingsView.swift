import AgentCore
import SwiftUI

enum SettingsRoute: Hashable {
    case schedule
}

/// Main Settings screen: core connections up top with live status, secondary
/// preferences tucked into subpages, no inline tutorials or walls of text.
struct SettingsView: View {
    @Binding var path: [SettingsRoute]
    @Environment(AppModel.self) private var model
    @Environment(SystemSchedule.self) private var schedule
    @Environment(AssistantIdentity.self) private var identity
    @State private var openAfterShare = ShareOpenPreference.enabled

    private var activeLink: DesktopLink { model.desktops.activeLink ?? model.desktop }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    NavigationLink(destination: ProviderSettingsView()) {
                        HStack {
                            Label("模型设置", systemImage: "sparkles")
                            Spacer()
                            Text(modelStatusText)
                                .font(.subheadline)
                                .foregroundStyle(modelConfigured ? Color.secondary : Color.orange)
                                .lineLimit(1)
                        }
                    }
                    NavigationLink(destination: DesktopSettingsView()) {
                        HStack {
                            Label("手机联动", systemImage: "desktopcomputer")
                            Spacer()
                            Text(desktopStatusText)
                                .font(.subheadline)
                                .foregroundStyle(desktopOnline ? Color.teal : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section("偏好") {
                    NavigationLink(destination: ScheduleSettingsView(schedule: schedule)) {
                        HStack {
                            Label("日程与提醒", systemImage: "calendar.badge.clock")
                            Spacer()
                            Text(schedule.mode.title)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings-schedule")

                    NavigationLink(destination: AssistantNameView()) {
                        HStack {
                            Label("助理名字与 Siri", systemImage: "person.wave.2")
                            Spacer()
                            Text(identity.name)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings-assistant-name")

                    Toggle(isOn: Binding(
                        get: { openAfterShare },
                        set: { on in
                            openAfterShare = on
                            ShareOpenPreference.set(on)
                        }
                    )) {
                        Label("分享后自动打开", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("open-app-after-share")
                }

                Section("数据") {
                    NavigationLink(destination: UsageStatsView()) {
                        Label("用量统计", systemImage: "chart.bar")
                    }
                    NavigationLink(destination: DiagnosticsView()) {
                        Label("存储与维护", systemImage: "internaldrive")
                    }
                }
            }
            .navigationTitle("设置")
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .schedule:
                    ScheduleSettingsView(schedule: schedule)
                }
            }
            .onAppear { openAfterShare = ShareOpenPreference.enabled }
        }
    }

    private var modelConfigured: Bool {
        guard let instance = model.providers.defaultInstance else { return false }
        return model.providers.hasSecret(instance)
    }

    private var modelStatusText: String {
        guard let instance = model.providers.defaultInstance else { return "未配置" }
        guard model.providers.hasSecret(instance) else { return "未填 Key" }
        return instance.defaultModel.isEmpty ? instance.displayName : instance.defaultModel
    }

    private var desktopOnline: Bool {
        if case .reachable = activeLink.reachability, activeLink.config != nil { return true }
        return false
    }

    private var desktopStatusText: String {
        guard activeLink.config != nil else { return "未连接" }
        switch activeLink.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "连接中…"
        case .unreachable: return "已配对"
        }
    }
}

/// Settings → 助理名字与 Siri: what the user calls the assistant, plus the
/// Shortcuts-app guide (Apple does not let an app create personal shortcuts).
struct AssistantNameView: View {
    @Environment(AssistantIdentity.self) private var identity
    @State private var draft = ""
    @State private var saved = false

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownName: String { trimmed.isEmpty ? identity.name : trimmed }
    private var canSave: Bool { !trimmed.isEmpty && trimmed.count <= AssistantIdentity.maxLength }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("助理名字")
                    Spacer()
                    TextField("助理", text: $draft)
                        .multilineTextAlignment(.trailing).disableAutocorrection(true)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 140)
                        .accessibilityIdentifier("assistant-name-field")
                    Button("保存") {
                        if identity.update(to: draft) { saved = true }
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("assistant-name-save")
                }
                if saved {
                    Label("已更新，小组件会显示新名字", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.green)
                }
            } header: { Text("怎么称呼") } footer: {
                Text("名字只用于小组件和你自己建的快捷指令，Siri 本身不需要知道。")
            }

            Section {
                ShortcutGuide(name: shownName)
            } header: { Text("对 Siri 说“\(shownName)”") } footer: {
                Text("这是系统「快捷指令」App 里的个人快捷方式，App 不能替你创建，照上面四步建一次即可。之后说“嘿 Siri，\(shownName)”，再说你要做的事。")
            }
        }
        .navigationTitle("助理名字与 Siri")
        .onAppear { draft = identity.name }
        .onChange(of: draft) { _, _ in saved = false }
    }
}

/// Steps for the Shortcuts app so "Hey Siri, <name>" works without saying
/// the app's name. Apple does not let an app create personal shortcuts, so
/// this is a copy-the-user-can-follow guide; the name is interpolated.
struct ShortcutGuide: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("对 Siri 说“\(name)”就能直接交代事情，不用念 App 名。需要在系统「快捷指令」App 里建一次：")
                .font(.subheadline).foregroundStyle(.secondary)
            step(1, "新建快捷指令，添加动作「听写文本」（Dictate Text），语言选中文，关掉“完成后停止”）")
            step(2, "添加动作「URL」，填：", code: "crabagent://assistant?text=[听写的文本]")
            step(3, "添加动作「打开 URL」")
            step(4, "在快捷指令详情里打开「在 Siri 中显示」，把短语改成你想要的，比如“\(name)”")
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.teal)
                Text("URL 里空格会自动编码，不用处理。建好后 Siri 听完你说的下一句就会打开 \(name) 开始处理。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func step(_ n: Int, _ text: String, code: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.weight(.bold)).frame(width: 20, height: 20)
                .background(.teal.opacity(0.15), in: Circle()).foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.subheadline)
                if let code {
                    Text(code).font(.caption.monospaced()).padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// Settings → 日程与提醒: calendar privacy mode and proactive reminder switches.
struct ScheduleSettingsView: View {
    @Environment(SuggestionCenter.self) private var center
    let schedule: SystemSchedule
    @State private var deniedHint = false

    var body: some View {
        Form {
            Section {
                Picker("日历显示", selection: Binding(
                    get: { schedule.mode },
                    set: { choice in
                        schedule.setMode(choice)
                        if choice != .off && schedule.state == .unconnected {
                            _Concurrency.Task { await schedule.connectCalendar() }
                        }
                    }
                )) {
                    ForEach(SystemSchedule.Mode.allCases) { Text($0.title).tag($0) }
                }
                if schedule.state == .blocked {
                    Button("打开系统设置") { openAppSettings() }
                }
            } header: {
                Text("日历")
            } footer: {
                Text("详情仅保存在本机，不会发送给 AI。")
            }

            Section {
                ForEach(Suggestion.Kind.allCases) { kind in
                    Toggle(isOn: Binding(
                        get: { center.preferences.isEnabled(kind) },
                        set: { on in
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
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(detail(kind)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(kind == .event && schedule.mode != .detailed)
                    .accessibilityIdentifier("suggestion-toggle-\(kind.rawValue)")
                }

                if center.preferences.isEnabled(.event) {
                    Picker("提前提醒", selection: Binding(
                        get: { center.preferences.eventLeadMinutes },
                        set: { center.setLeadMinutes($0) }
                    )) {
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
            } header: {
                Text("主动提醒")
            } footer: {
                Text("日程通知需将日历显示设为「本机显示详情」；跟进和待确认记忆仅在「今天」显示。")
            }
            .onChange(of: center.authorization) { _, status in
                if status != .denied { deniedHint = false }
            }
        }
        .navigationTitle("日程与提醒")
    }

    private func detail(_ kind: Suggestion.Kind) -> String {
        switch kind {
        case .event: schedule.mode == .detailed ? "开始前发送系统通知" : "需开启「本机显示详情」"
        case .followUp: "超过一天未处理的跟进事项"
        case .memoryInbox: "待确认记忆达到 3 条时提示"
        }
    }
}
