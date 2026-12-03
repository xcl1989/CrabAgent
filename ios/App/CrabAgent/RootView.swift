import AgentCore
import EventKit
import SwiftUI
import UIKit

struct RootView: View {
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
    private enum PersonalPage: Hashable { case memories, artifacts }
    @State private var ready = false
    @State private var showBriefing = false
    @State private var prefillDraft: String?
    /// Siri request waiting to be sent; bumped per request.
    @State private var autoSendToken = 0

    enum Tab: Hashable { case today, chat, personal, settings }

    var body: some View {
        TabView(selection: $tab) {
            TodayView(
                onChat: startChat,
                onContinue: continueChat,
                onMemories: { tab = .personal; personalPath = [.memories] },
                onSettings: { tab = .settings },
                onOpenSuggestion: { openBriefing(id: $0) },
                onTellAssistant: { tab = .personal; profileAddingRequested += 1 },
                prefillReminder: todayReminder
            )
            .tabItem { Label("今天", systemImage: "sun.max") }.tag(Tab.today)
            ChatView(tab: $tab, ready: ready, autoSendToken: autoSendToken) { showingConversations = true }
                .sheet(isPresented: $showingConversations) { ConversationListView() }
                .tabItem { Label("助手", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.chat)
            personalView
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(Tab.personal)
            settingsView
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .tint(.teal)
        .approvalSheet()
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
            if AssistantInbox.handle(url: url) {
                // Cold start: the box is consumed by the drain loop once ready.
                // Warm: wake the loop immediately so it does not wait a tick.
                AssistantInbox.revision &+= 1
            }
        }
        .task(id: "siri-inbox") { await drainAssistantInbox() }
    }

    /// Consume whatever Siri delivered. Cold start: the intent ran before
    /// the UI existed, so the box is already populated. Foreground: the
    /// revision bump below wakes this loop.
    private func drainAssistantInbox() async {
        while true {
            // Only take once the model/store are usable, so a cold-start
            // request is never dropped on the floor before we can act on it.
            if ready, AssistantInbox.pending != nil, let pending = AssistantInbox.take() {
                await routeAssistantRequest(pending)
            }
            try? await _Concurrency.Task.sleep(for: .milliseconds(200))
        }
    }

    private func routeAssistantRequest(_ pending: AssistantInbox.Pending) async {
        // A Siri request is a new task, not a continuation of whatever
        // conversation happened to be open.
        guard !model.isRunning else { return }
        _ = await model.newConversation()
        tab = .chat
        if let request = pending.request {
            model.draft = request
            autoSendToken &+= 1
        }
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
        if phase == .background { _Concurrency.Task { await model.runMemoryExtraction() } }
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

    private func startChat() {
        if ready && !model.isRunning {
            _Concurrency.Task { await model.newConversation(); tab = .chat }
        } else { tab = .chat }
    }

    private func continueChat(_ id: String) {
        _Concurrency.Task { await model.activate(id); tab = .chat }
    }

    private var personalView: some View {
        NavigationStack {
            ProfileView(addRequest: profileAddingRequested)
                .navigationDestination(for: PersonalPage.self) { page in
                    switch page {
                    case .memories: MemoryPanelView()
                    case .artifacts: ArtifactPanelView()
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
                AssistantNameSection()
                SuggestionSettingsSection(schedule: schedule)
                Section {
                    NavigationLink(destination: ProviderSettingsView()) {
                        Label("模型设置", systemImage: "sparkles")
                    }
                }
            }.navigationTitle("设置")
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
