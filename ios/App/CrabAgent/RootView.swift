import AgentCore
import CoreSpotlight
import EventKit
import SwiftUI
import UIKit

struct RootView: View {
    let shareInbox: ShareInbox?
    @Environment(AppModel.self) private var model
    @Environment(SystemSchedule.self) private var schedule
    @Environment(SuggestionCenter.self) private var suggestions
    @Environment(BriefingStore.self) private var briefings
    @Environment(AssistantIdentity.self) private var identity
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .today
    @State private var bootstrapped = false
    @State private var showingConversations = false
    @State private var personalPath: [PersonalPage] = []
    private enum PersonalPage: Hashable { case memories, artifacts, notes(String?) }
    @State private var ready = false
    @State private var voiceTrigger = 0
    @State private var showBriefing = false
    @State private var prefillDraft: String?
    @State private var autoSend: AssistantAutoSend?
    @State private var drainingShares = false
    @State private var failedShares: [UUID] = []
    @State private var shareError: String?
    @State private var showingSearch = false
    @State private var pendingDesktopNav: DesktopLinkInbox.Pending?

    enum Tab: Hashable { case today, desktop, chat, personal, settings }

    var body: some View {
        TabView(selection: $tab) {
            TodayView(
                onChat: startChat,
                onContinue: continueChat,
                onMemories: { tab = .personal; personalPath = [.memories] },
                onNotes: { tab = .personal; personalPath = [.notes(nil)] },
                onSettings: { tab = .settings },
                onOpenSuggestion: { openBriefing(id: $0) },
                onTellAssistant: { tab = .personal; profileAddingRequested += 1 },
                onSearch: { showingSearch = true },
                prefillReminder: todayReminder,
                openVoiceRequest: voiceTrigger
            )
            .tabItem { Label("今天", systemImage: "sun.max") }.tag(Tab.today)
            DesktopView(pendingNavigation: $pendingDesktopNav)
                .tabItem { Label("桌面", systemImage: "desktopcomputer") }.tag(Tab.desktop)
            ChatView(tab: $tab, ready: ready, autoSend: $autoSend) { showingConversations = true }
                .sheet(isPresented: $showingConversations) { ConversationListView() }
                .tabItem { Label("助手", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.chat)
            personalView
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(Tab.personal)
            settingsView
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .tint(.teal)
        .modifier(ShareInboxObservers(
            ready: ready, isRunning: model.isRunning, isActive: scenePhase == .active,
            refresh: drainSharesIfReady, isImporting: model.isImportingShare,
            error: $shareError, hasFailedItems: !failedShares.isEmpty, discard: discardFailedShares
        ))
        .approvalSheet()
        .sheet(isPresented: $showingSearch) {
            SearchView(
                tab: $tab,
                onOpenConversation: { id in continueChat(id) },
                onOpenMemories: { personalPath = [.memories] },
                onOpenNotes: { personalPath = [.notes(nil)] }
            )
        }
        .sheet(isPresented: $showBriefing) {
            BriefingCard(
                onOpenConversation: { id in showBriefing = false; continueChat(id) },
                onCreateReminder: { draft in
                    showBriefing = false
                    tab = .today
                    todayReminder = draft
                },
                onDraft: { text in
                    showBriefing = false
                    tab = .chat
                    prefillDraft = text
                }
            )
        }
        .modifier(SuggestionObservers(
            refresh: { _Concurrency.Task { await refreshSuggestions() } },
            refreshSchedule: { schedule.refresh() },
            mode: schedule.mode, dataRevision: schedule.dataRevision, revision: suggestions.revision,
            isActive: scenePhase == .active
        ))
        .task(id: "lifecycle") { await bootstrapIfNeeded() }
        .task(id: "pending-tap") { await openPendingTap() }
        .onChange(of: scenePhase) { _, phase in handleScene(phase) }
        .onChange(of: prefillDraft) { _, text in if let text { model.draft = text; prefillDraft = nil } }
        .onAppear { suggestions.onOpenSuggestion = { id in openBriefing(id: id) } }
        .onOpenURL { url in
            if OpenInInbox.handle(url: url) {
                // "用其他应用打开" (WeChat → CrabAgent). Cold start: drained
                // once bootstrapped; warm: import right away.
                OpenInInbox.revision &+= 1
                _Concurrency.Task { await drainOpenIn() }
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "voice" {
                tab = .today
                voiceTrigger &+= 1
            } else if DesktopLinkInbox.handle(url: url) {
                tab = .desktop
                if let pending = DesktopLinkInbox.take() {
                    pendingDesktopNav = pending
                }
            } else if AssistantInbox.handle(url: url) {
                // Cold start: the box is consumed by the drain loop once ready.
                // Warm: wake the loop immediately so it does not wait a tick.
                AssistantInbox.revision &+= 1
            }
        }
        .task(id: "open-in") {
            // Poll so a URL that arrived during cold start is not lost.
            while true {
                if ready { await drainOpenIn() }
                do { try await _Concurrency.Task.sleep(for: .milliseconds(300)) } catch { return }
            }
        }
        .task(id: "siri-inbox") { await drainAssistantInbox() }
        .task(id: "desktop-inbox") { await openPendingDesktopLink() }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let target = SpotlightIndexer.parse(activity: activity) else { return }
            switch target {
            case .note(let id):
                tab = .personal
                personalPath = [.notes(id)]
            case .conversation(let id):
                continueChat(id)
            }
        }
    }

    /// Consume whatever Siri delivered. Cold start: the intent ran before
    /// the UI existed, so the box is already populated. Foreground: the
    /// revision bump below wakes this loop.
    private func drainAssistantInbox() async {
        while true {
            // Only take once the model/store are usable, so a cold-start
            // request is never dropped on the floor before we can act on it.
            if ready, !drainingShares, !model.isRunning, let pending = AssistantInbox.take() {
                await routeAssistantRequest(pending)
            }
            do { try await _Concurrency.Task.sleep(for: .milliseconds(200)) } catch { return }
        }
    }

    private func routeAssistantRequest(_ pending: AssistantInbox.Pending) async {
        // A Siri request is a new task, not a continuation of whatever
        // conversation happened to be open.
        guard let conversation = await model.newConversation(), model.activeConversationID == conversation.id else { return }
        tab = .chat
        if let request = pending.request {
            model.draft = request
            autoSend = AssistantAutoSend(conversationID: conversation.id, text: request)
        }
    }

    private func drainSharesIfReady() {
        guard ready, scenePhase == .active, !drainingShares, !model.isRunning, shareError == nil,
              let shareInbox else { return }
        drainingShares = true
        _Concurrency.Task {
            defer { drainingShares = false }
            do {
                let pending = try shareInbox.pending()
                failedShares = []
                for id in pending {
                    guard scenePhase == .active, !model.isRunning else { break }
                    do {
                        let (entry, url) = try shareInbox.read(id)
                        if let doc = try await model.importShare(id: id, from: url, displayName: entry.name) {
                            showingConversations = false
                            showBriefing = false
                            tab = .chat
                            // "Share → conclusion": the answer is ready before the
                            // user types. Fire-and-forget; the card shows a skeleton.
                            _Concurrency.Task { await model.digestDocument(doc) }
                        }
                        try shareInbox.remove(id)
                    } catch ContainerError.busy {
                        break
                    } catch {
                        failedShares.append(id)
                    }
                }
                if !failedShares.isEmpty {
                    shareError = "有 \(failedShares.count) 份分享未能导入。可移除收件箱里的副本，也可返回 App 后重试。"
                }
            } catch {
                shareError = "暂时无法读取分享收件箱，返回 App 后会重试。"
            }
        }
    }

    /// Import files the system handed us ("Open in CrabAgent") into the
    /// active conversation — or a fresh one when none is usable. Mirrors
    /// the share drain: one at a time, surface the reason, never block.
    private func drainOpenIn() async {
        guard ready, !model.isRunning, !model.isImportingShare, !OpenInInbox.pending.isEmpty else { return }
        guard let url = OpenInInbox.pending.first else { return }
        do {
            // An untouched empty conversation is the natural home; otherwise
            // start a fresh one so the file never lands in an unrelated chat.
            if !(model.activeConversation?.lastMessageSeq == 0 && model.documents.isEmpty) {
                _ = try await model.newConversation()
            }
            let doc = try await model.importDocument(from: url)
            _ = OpenInInbox.takeFirst()
            tab = .chat
            _Concurrency.Task { await model.digestDocument(doc) }
        } catch {
            _ = OpenInInbox.takeFirst()
            model.lastError = "无法打开这份文件：\(Self.describe(error))"
        }
    }

    private static func describe(_ error: Error) -> String {
        if let failure = error as? ContainerError {
            switch failure {
            case .tooLarge: return "超过 20 MB。"
            case .unsupportedType(let ext): return "不支持的格式（\(ext)）。"
            case .extractionFailed: return "无法识别内容。"
            case .noActiveConversation: return "没有可用的对话。"
            case .busy: return "正在处理其他内容，请稍后再试。"
            case .storageUnavailable: return "本机存储不可用。"
            }
        }
        return error.localizedDescription
    }

    private func discardFailedShares() {
        guard let shareInbox else { return }
        let ids = failedShares
        failedShares = []
        for id in ids { try? shareInbox.remove(id) }
    }

    private func bootstrapIfNeeded() async {
        schedule.refresh()
        guard !bootstrapped else { return }
        bootstrapped = true
        await model.bootstrapConversations()
        ready = true
        await suggestions.syncScheduledIDs()
        await suggestions.refreshAuthorization()
        await refreshSuggestions()
    }

    private func openPendingTap() async {
        guard let pending = NotificationRouter.pendingSuggestionID else { return }
        NotificationRouter.pendingSuggestionID = nil
        try? await _Concurrency.Task.sleep(for: .seconds(1))
        openBriefing(id: pending)
    }

    private func handleScene(_ phase: ScenePhase) {
        if phase == .active {
            schedule.refresh()
            _Concurrency.Task { await refreshSuggestions() }
        }
        if phase == .background {
            _Concurrency.Task {
                await model.runMemoryExtraction()
                await model.runAutoArchive()
            }
        }
        if phase == .active {
            // Drain any todos completed from the interactive Home Screen widget.
            let completedFromWidget = WidgetSnapshotStore.drainWidgetCompletions()
            if !completedFromWidget.isEmpty {
                _Concurrency.Task {
                    for id in completedFromWidget { _ = await model.completeTodo(id, true) }
                }
            }
            // Documents imported before a model was configured get their
            // digest once one exists.
            _Concurrency.Task { await model.digestPendingDocuments() }
        }
    }

    /// Gather live data and let the engine decide. Pure read; the only side
    /// effect is scheduling/removing system notifications for events.
    private func refreshSuggestions() async {
        await suggestions.refreshAuthorization()
        let pending = await model.memories.all().filter { $0.confidence == .pending && !$0.archived }.count
        let followUps = model.activeConversations.filter { $0.followUp == true }.map {
            SuggestionEngine.Input.FollowUp(conversationID: $0.id, title: $0.title, lastActive: $0.lastActiveAt)
        }
        let events = schedule.upcoming.map {
            SuggestionEngine.Input.Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end, location: $0.location, isAllDay: $0.isAllDay)
        }
        await suggestions.refresh(events: events, followUps: followUps, pendingMemories: pending)
    }

    @State private var todayReminder: ReminderDraft?
    @State private var profileAddingRequested = 0

    /// Build the local half from data already on the device; the model half
    /// is generated inside the card.
    private func openBriefing(id: String) {
        guard let suggestion = suggestions.suggestion(forID: id) else { return }
        let item = briefingItem(for: suggestion)
        let related = model.activeConversations
            .filter { $0.followUp == true }
            .map { Briefing.FollowUpRef(conversationID: $0.id, title: $0.title) }
        let when = whenLine(for: suggestion)
        let whereLine = whereLine(for: suggestion)
        let local = Briefing.LocalBrief(item: item, relatedFollowUps: related, whenLine: when, whereLine: whereLine)
        briefings.open(local, id: id)
        showBriefing = true
    }

    private func briefingItem(for suggestion: Suggestion) -> Briefing.Item {
        switch suggestion {
        case .event(_, let title, let start, let location):
            return Briefing.Item(title: title, start: start, end: nil, location: location,
                                 kind: .event, hasDetail: schedule.mode == .detailed)
        case .followUp(_, let title, _):
            return Briefing.Item(title: title, kind: .life)
        case .memoryInbox(let count):
            return Briefing.Item(title: "\(count) 条记忆等你确认", kind: .life)
        }
    }

    private func whenLine(for suggestion: Suggestion) -> String {
        let zh = Locale(identifier: "zh_CN")
        switch suggestion {
        case .event(_, _, let start, _):
            return start.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(zh))
        case .followUp(_, _, let last):
            return "上次处理 " + last.formatted(Date.RelativeFormatStyle(presentation: .named, locale: zh))
        case .memoryInbox:
            return "助手提炼的候选，确认后才会使用"
        }
    }

    private func whereLine(for suggestion: Suggestion) -> String? {
        if case .event(_, _, _, let location) = suggestion { return location }
        return nil
    }

    /// A notification tapped while the app was cold: route once the UI exists.
    private func openPendingDesktopLink() async {
        while true {
            if ready, let pending = DesktopLinkInbox.take() {
                tab = .desktop
                pendingDesktopNav = pending
            }
            do { try await _Concurrency.Task.sleep(for: .milliseconds(300)) } catch { return }
        }
    }

    private func startChat() {
        if ready && !model.isRunning && !model.isImportingShare {
            _Concurrency.Task { await model.newConversation(); tab = .chat }
        } else { tab = .chat }
    }

    private func continueChat(_ id: String) {
        _Concurrency.Task { await model.activate(id); tab = .chat }
    }

    private var personalView: some View {
        NavigationStack(path: $personalPath) {
            ProfileView(addRequest: profileAddingRequested, onSearch: { showingSearch = true })
                .navigationDestination(for: PersonalPage.self) { page in
                    switch page {
                    case .memories: MemoryPanelView()
                    case .artifacts: ArtifactPanelView()
                    case .notes(let id): NotesPanelView(initialNoteID: id)
                    }
                }
        }
    }

    private var settingsView: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("日历显示", selection: Binding(get: { schedule.mode }, set: { choice in
                        schedule.setMode(choice)
                        if choice != .off && schedule.state == .unconnected {
                            _Concurrency.Task { await schedule.connectCalendar() }
                        }
                    })) {
                        ForEach(SystemSchedule.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    if schedule.state == .blocked { Button("打开系统设置") { openAppSettings() } }
                } header: { Text("日程与隐私") } footer: {
                    Text("iOS 需要完整日历权限才能读取。基础模式仅使用忙碌时段；详情不写入记忆，也不会发送给 AI。")
                }
                ShareSettingsSection()
                AssistantNameSection()
                SuggestionSettingsSection(schedule: schedule)
                Section {
                    NavigationLink(destination: ProviderSettingsView()) {
                        Label("模型设置", systemImage: "sparkles")
                    }
                    NavigationLink(destination: UsageStatsView()) {
                        Label("用量统计", systemImage: "chart.bar")
                    }
                    NavigationLink(destination: DesktopSettingsView()) {
                        Label("手机联动", systemImage: "desktopcomputer")
                    }
                    NavigationLink(destination: DiagnosticsView()) {
                        Label("诊断与存储", systemImage: "internaldrive")
                    }
                }
            }.navigationTitle("设置")
        }
    }
}

private struct ShareInboxObservers: ViewModifier {
    let ready: Bool
    let isRunning: Bool
    let isActive: Bool
    let refresh: () -> Void
    let isImporting: Bool
    @Binding var error: String?
    let hasFailedItems: Bool
    let discard: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: ready, initial: true) { _, _ in refresh() }
            .onChange(of: isActive) { _, _ in refresh() }
            .onChange(of: isRunning) { _, _ in refresh() }
            .overlay(alignment: .top) {
                if isImporting {
                    ProgressView("正在导入分享内容…")
                        .padding(12).background(.regularMaterial, in: Capsule()).padding(8)
                }
            }
            .alert("分享导入", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("稍后重试", role: .cancel) {}
                if hasFailedItems { Button("移除失败项目", role: .destructive, action: discard) }
            } message: {
                Text(error ?? "")
            }
    }
}

private struct SuggestionObservers: ViewModifier {
    let refresh: () -> Void
    let refreshSchedule: () -> Void
    let mode: SystemSchedule.Mode
    let dataRevision: Int
    let revision: Int
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: mode) { _, _ in refresh() }
            .onChange(of: dataRevision) { _, _ in refresh() }
            .onChange(of: revision) { _, _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
                if isActive { refreshSchedule() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if isActive { refreshSchedule() }
            }
    }
}
