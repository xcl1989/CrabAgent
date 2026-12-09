import AgentCore
import AppIntents
import SwiftUI
import UIKit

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
        guard let instance = model.defaultProvider else { return false }
        return model.providers.hasSecret(instance)
    }

    private var modelStatusText: String {
        guard let instance = model.defaultProvider else { return "未配置" }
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

/// Settings → 助理名字与 Siri: custom assistant name, built-in Siri App
/// Shortcuts, streamlined 2-step custom Siri trigger guide, and iOS 18
/// hardware/widget quick-launch tips.
struct AssistantNameView: View {
    @Environment(AssistantIdentity.self) private var identity
    @Environment(\.openURL) private var openURL
    @State private var draft = ""
    @State private var saved = false
    @State private var showAdvancedURL = false
    @State private var copiedURL = false
    @FocusState private var nameFocused: Bool

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownName: String { trimmed.isEmpty ? identity.name : trimmed }
    private var isTooLong: Bool { trimmed.count > AssistantIdentity.maxLength }
    private var canSave: Bool {
        AssistantIdentity.isValidName(trimmed) && trimmed != identity.name
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Text("助理名字")
                    TextField("助理", text: $draft)
                        .multilineTextAlignment(.trailing)
                        .disableAutocorrection(true)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit { saveName() }
                        .accessibilityIdentifier("assistant-name-field")
                    Button("保存") { saveName() }
                        .buttonStyle(.borderless)
                        .disabled(!canSave)
                        .accessibilityIdentifier("assistant-name-save")
                }
                if isTooLong {
                    Text("最多 \(AssistantIdentity.maxLength) 个字")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if saved {
                    Label("已更新，助手页面与小组件将立即使用新名字", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            } header: { Text("怎么称呼") } footer: {
                Text("用于助手页面、桌面小组件和控制中心按钮。")
            }

            Section {
                SiriTipView(intent: AssistantIntent())
                    .siriTipViewStyle(.automatic)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                VStack(alignment: .leading, spacing: 6) {
                    Text("可直接使用中文别名，例如：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("“嘿 Siri，让小蟹帮我” · “问小蟹” · “打开小蟹”")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.vertical, 2)

                ShortcutsLink()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
            } header: { Text("直接对 Siri 说") } footer: {
                Text("开箱即用，无需额外配置。已内置“小蟹”“蟹助理”作为 CrabAgent 的中文别名。")
            }

            Section {
                ShortcutGuide(name: shownName)

                Button {
                    if let url = URL(string: "shortcuts://create-shortcut") {
                        openURL(url)
                    }
                } label: {
                    Label("去「快捷指令」新建", systemImage: "plus.app")
                }
                .accessibilityIdentifier("open-shortcuts-create")

                DisclosureGroup("高级：URL Scheme", isExpanded: $showAdvancedURL) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("如需在自动化中直接传入预设文字，可打开以下链接（文本请先做 URL 编码）：")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text("crabagent://assistant?text=")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                            Button {
                                UIPasteboard.general.string = "crabagent://assistant?text="
                                copiedURL = true
                            } label: {
                                Label(copiedURL ? "已复制" : "复制", systemImage: copiedURL ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .font(.subheadline)
            } header: { Text("自定义口令：对 Siri 说“\(shownName)”") } footer: {
                Text("建好后说“嘿 Siri，\(shownName)”，听到“你想让我做什么？”后直接说出内容，会自动打开 CrabAgent 开始处理。")
            }

            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("操作按钮 / 锁屏 / 控制中心")
                            .font(.subheadline)
                        Text("添加「找助理」或「语音速记」控制按钮，不方便出声时一键直达。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "hand.tap")
                        .foregroundStyle(.teal)
                }

                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("主屏幕与锁屏小组件")
                            .font(.subheadline)
                        Text("添加「找助理」小组件，会显示为你设置的名字“\(shownName)”。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "rectangle.grid.2x2")
                        .foregroundStyle(.teal)
                }
            } header: { Text("更快的免语音入口") }
        }
        .navigationTitle("助理名字与 Siri")
        .onAppear { draft = identity.name }
        .onChange(of: draft) { _, _ in saved = false }
    }

    private func saveName() {
        guard canSave else { return }
        if identity.update(to: draft) {
            draft = identity.name
            saved = true
            nameFocused = false
        }
    }
}

/// Streamlined 2-step guide using the native `AssistantIntent` action instead
/// of manual Dictate Text + URL encoding + Open URL.
struct ShortcutGuide: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("想直接说“嘿 Siri，\(name)”而不念 App 名，只需在「快捷指令」里添加 1 个原生动作：")
                .font(.subheadline).foregroundStyle(.secondary)
            step(
                1,
                "点下方按钮新建快捷指令，搜索 CrabAgent 并添加动作「让助理处理」",
                detail: "参数“请求”保持空白（或设为“每次询问”），Siri 就会自动追问你要做什么。"
            )
            step(
                2,
                "点顶部名称，把这条快捷指令改名为“\(name)”",
                detail: "在 iOS 中，快捷指令的名称本身就是 Siri 口令。"
            )
        }
        .padding(.vertical, 4)
    }

    private func step(_ n: Int, _ text: String, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.weight(.bold)).frame(width: 20, height: 20)
                .background(.teal.opacity(0.15), in: Circle()).foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.subheadline)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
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
