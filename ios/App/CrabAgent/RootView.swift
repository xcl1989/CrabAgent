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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var tab: Tab = .today
    @State private var bootstrapped = false
    @State private var showingConversations = false
    @State private var personalPath: [PersonalPage] = []
    @State private var settingsPath: [SettingsRoute] = []
    private enum PersonalPage: Hashable {
        case memories(search: String?, includeSensitive: Bool)
        case artifacts
        case skills(search: String?)
        case notes(String?)
    }
    @State private var ready = false
    @State private var voiceTrigger = 0
    @State private var scanTrigger = 0
    @State private var openTodoID: String?
    @State private var showBriefing = false
    @State private var prefillDraft: String?
    @State private var autoSend: AssistantAutoSend?
    @State private var drainingShares = false
    @State private var drainingOpenIn = false
    @State private var failedShares: [UUID] = []
    @State private var shareError: String?
    @State private var showingSearch = false
    @State private var pendingDesktopNav: DesktopLinkInbox.Pending?
    @State private var pendingDesktopPair: DesktopLinkInbox.Pair?

    enum Tab: Hashable, CaseIterable, Identifiable {
        case today, desktop, chat, personal, settings
        var id: Self { self }

        var title: String {
            switch self {
            case .today: return "今天"
            case .desktop: return "桌面"
            case .chat: return "助手"
            case .personal: return "我的"
            case .settings: return "设置"
            }
        }

        var systemImage: String {
            switch self {
            case .today: return "sun.max"
            case .desktop: return "desktopcomputer"
            case .chat: return "bubble.left.and.bubble.right"
            case .personal: return "person.crop.circle"
            case .settings: return "gearshape"
            }
        }
    }

    private var pendingDesktopApprovals: Int {
        model.desktops.hasDesktop ? model.desktops.totalPendingApprovals : model.desktop.requests.count
    }

    private var todayContent: some View {
        TodayView(
            onChat: startChat,
            onContinue: continueChat,
            onMemories: { tab = .personal; personalPath = [.memories(search: nil, includeSensitive: false)] },
            onNotes: { noteID in tab = .personal; personalPath = [.notes(noteID)] },
            onSettings: { tab = .settings; settingsPath = [.schedule] },
            onOpenProviders: { tab = .settings; settingsPath = [.providers] },
            onOpenDesktop: { tab = .desktop },
            onOpenDesktopTarget: { target in
                tab = .desktop
                pendingDesktopNav = target
            },
            onOpenSuggestion: { openBriefing(id: $0) },
            onOpenEvent: { openBriefing(for: $0) },
            onTellAssistant: { tab = .personal; profileAddingRequested += 1 },
            onSearch: { showingSearch = true },
            onConsumePrefill: { todayReminder = nil },
            onConsumeOpenTodo: { openTodoID = nil },
            prefillReminder: todayReminder,
            openVoiceRequest: voiceTrigger,
            openTodoID: openTodoID
        )
    }

    private var desktopContent: some View {
        DesktopView(pendingNavigation: $pendingDesktopNav, pendingPair: $pendingDesktopPair)
    }

    private var chatContent: some View {
        ChatView(
            tab: $tab,
            ready: ready,
            autoSend: $autoSend,
            openScanRequest: scanTrigger,
            onConversations: { showingConversations = true },
            onOpenProviders: { tab = .settings; settingsPath = [.providers] }
        )
        .sheet(isPresented: $showingConversations) { ConversationListView() }
    }

    private var settingsContent: some View {
        SettingsView(path: $settingsPath)
    }

    @ViewBuilder
    private var mainNavigation: some View {
        if horizontalSizeClass == .regular {
            NavigationSplitView {
                List(selection: Binding<Tab?>(get: { tab }, set: { if let next = $0 { tab = next } })) {
                    Section {
                        ForEach(Tab.allCases) { item in
                            HStack {
                                Label(item.title, systemImage: item.systemImage)
                                Spacer()
                                if item == .desktop && pendingDesktopApprovals > 0 {
                                    Text("\(pendingDesktopApprovals)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                            }
                            .tag(item)
                        }
                    }
                    Section {
                        Button {
                            showingSearch = true
                        } label: {
                            Label("全局搜索", systemImage: "magnifyingglass")
                        }
                    }
                }
                .listStyle(.sidebar)
                .navigationTitle("CrabAgent")
            } detail: {
                switch tab {
                case .today: todayContent
                case .desktop: desktopContent
                case .chat: chatContent
                case .personal: personalView
                case .settings: settingsContent
                }
            }
        } else {
            TabView(selection: $tab) {
                todayContent
                    .tabItem { Label("今天", systemImage: "sun.max") }.tag(Tab.today)
                desktopContent
                    .tabItem { Label("桌面", systemImage: "desktopcomputer") }.tag(Tab.desktop)
                    .badge(pendingDesktopApprovals)
                chatContent
                    .tabItem { Label("助手", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.chat)
                personalView
                    .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(Tab.personal)
                settingsContent
                    .tabItem { Label("设置", systemImage: "gearshape") }.tag(Tab.settings)
            }
        }
    }

    var body: some View {
        mainNavigation
        .tint(.teal)
        .modifier(ShareInboxObservers(
            ready: ready, isRunning: model.isRunning, isActive: scenePhase == .active,
            refresh: drainSharesIfReady, isImporting: model.isImportingShare,
            error: $shareError, hasFailedItems: !failedShares.isEmpty, discard: discardFailedShares
        ))
        .approvalSheet(isOnChatTab: tab == .chat, onGoToChat: { tab = .chat })
        .alert(
            "提示",
            isPresented: Binding(
                get: { tab != .chat && model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("好", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
        .sheet(isPresented: $showingSearch) {
            SearchView(
                tab: $tab,
                onOpenConversation: { id in continueChat(id) },
                onOpenMemories: { query in personalPath = [.memories(search: query, includeSensitive: true)] },
                onOpenNotes: { noteID in personalPath = [.notes(noteID)] },
                onOpenSkills: { query in personalPath = [.skills(search: query)] },
                onOpenArtifacts: { personalPath = [.artifacts] },
                onOpenTodo: { todoID in openTodoID = todoID }
            )
        }
        .sheet(isPresented: $showBriefing, onDismiss: { briefings.close() }) {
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
                },
                onOpenSettings: {
                    showBriefing = false
                    tab = .settings
                    settingsPath = [.providers]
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
        .onChange(of: scenePhase) { _, phase in handleScene(phase) }
        .onChange(of: model.todoRevision) { _, _ in
            guard ready else { return }
            _Concurrency.Task { await refreshSuggestions() }
        }
        .onChange(of: prefillDraft) { _, text in
            guard let text else { return }
            let existing = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            model.draft = existing.isEmpty ? text : (existing + "\n" + text)
            prefillDraft = nil
        }
        .onAppear { suggestions.onOpenSuggestion = { id in openBriefing(id: id) } }
        .onOpenURL { url in
            if OpenInInbox.handle(url: url) {
                // "用其他应用打开" (WeChat → CrabAgent). Cold start: drained
                // once bootstrapped; warm: triggered reactively via didReceive.
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "share-inbox" {
                // Opened from Share Extension: drain the shared file into chat
                // without creating a blank conversation on top of it.
                tab = .chat
                drainSharesIfReady()
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "today" {
                tab = .today
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "voice" {
                tab = .today
                voiceTrigger &+= 1
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "scan" {
                tab = .chat
                scanTrigger &+= 1
            } else if url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "chat" {
                let convID = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !convID.isEmpty, convID != "active" {
                    continueChat(convID)
                } else {
                    tab = .chat
                }
            } else if DesktopLinkInbox.handle(url: url) {
                drainDesktopLinkIfReady()
            } else if AssistantInbox.handle(url: url) {
                // Triggered reactively via AssistantInbox.didReceive / ready.
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OpenInInbox.didReceive).receive(on: RunLoop.main)) { _ in
            _Concurrency.Task { await drainOpenIn() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AssistantInbox.didReceive).receive(on: RunLoop.main)) { _ in
            _Concurrency.Task { await drainAssistantInboxIfReady() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DesktopLinkInbox.didReceive).receive(on: RunLoop.main)) { _ in
            drainDesktopLinkIfReady()
        }
        .onChange(of: ready) { _, isReady in
            guard isReady else { return }
            drainDesktopLinkIfReady()
            _Concurrency.Task {
                await drainOpenIn()
                await drainAssistantInboxIfReady()
            }
        }
        .onChange(of: model.isRunning) { _, running in
            guard !running, ready else { return }
            _Concurrency.Task {
                await drainOpenIn()
                await drainAssistantInboxIfReady()
            }
        }
        .onChange(of: drainingShares) { _, draining in
            guard !draining, ready else { return }
            _Concurrency.Task { await drainAssistantInboxIfReady() }
        }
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

    /// Consume whatever Siri delivered once the model/store are usable.
    private func drainAssistantInboxIfReady() async {
        guard ready, !drainingShares, !model.isRunning, let pending = AssistantInbox.take() else { return }
        await routeAssistantRequest(pending)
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
                        let (title, batchItems) = try shareInbox.readBatch(id)
                        if batchItems.count == 1, let only = batchItems.first, only.kind == .url {
                            let rawURL = (try? String(contentsOf: only.url, encoding: .utf8))?
                                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            guard let parsedURL = URL(string: rawURL) else { throw ShareInbox.Failure.invalid }
                            if let doc = try await model.importSharedURL(id: id, url: parsedURL, fallbackTitle: only.name) {
                                showingConversations = false
                                showBriefing = false
                                tab = .chat
                                _Concurrency.Task { await model.digestDocument(doc) }
                            }
                        } else if batchItems.count > 1 {
                            let filePairs = batchItems
                                .filter { $0.kind != .url }
                                .map { (url: $0.url, displayName: $0.name) }
                            let docs = try await model.importShareBatch(id: id, title: title, items: filePairs)
                            if !docs.isEmpty {
                                showingConversations = false
                                showBriefing = false
                                tab = .chat
                                for doc in docs {
                                    _Concurrency.Task { await model.digestDocument(doc) }
                                }
                            }
                        } else if let only = batchItems.first {
                            if let doc = try await model.importShare(id: id, from: only.url, displayName: only.name) {
                                showingConversations = false
                                showBriefing = false
                                tab = .chat
                                // "Share → conclusion": the answer is ready before the
                                // user types. Fire-and-forget; the card shows a skeleton.
                                _Concurrency.Task { await model.digestDocument(doc) }
                            }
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
    /// active conversation — or a fresh one when none is usable. Serialised
    /// with `drainingOpenIn` so slow OCR imports never re-enter and duplicate.
    private func drainOpenIn() async {
        guard ready, !drainingOpenIn, !model.isRunning, !model.isImportingShare else { return }
        drainingOpenIn = true
        defer { drainingOpenIn = false }
        while !model.isRunning, !model.isImportingShare, let url = OpenInInbox.takeFirst() {
            do {
                // An untouched empty conversation is the natural home; otherwise
                // start a fresh one so the file never lands in an unrelated chat.
                if !(model.activeConversation?.lastMessageSeq == 0 && model.documents.isEmpty) {
                    _ = try await model.newConversation()
                }
                let doc = try await model.importDocument(from: url)
                tab = .chat
                _Concurrency.Task { await model.digestDocument(doc) }
            } catch {
                model.lastError = "无法打开这份文件：\(Self.describe(error))"
            }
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
        NetworkPathObserver.shared.start()
        schedule.refresh()
        guard !bootstrapped else { return }
        bootstrapped = true
        await model.bootstrapConversations()
        ready = true
        await suggestions.syncScheduledIDs()
        await suggestions.refreshAuthorization()
        await refreshSuggestions()
        openPendingTapIfNeeded()
        await refreshDesktopBadgeIfNeeded()
    }

    private func refreshDesktopBadgeIfNeeded() async {
        guard tab != .desktop else { return }
        if model.desktops.hasDesktop {
            await model.desktops.refreshAll()
            return
        }
        guard model.desktop.isPaired, model.desktop.config != nil else { return }
        await model.desktop.refresh()
    }

    private func openPendingTapIfNeeded() {
        let pending = NotificationRouter.pendingSuggestionID ?? suggestions.consumePendingTap()
        NotificationRouter.pendingSuggestionID = nil
        guard let pending else { return }
        openBriefing(id: pending)
    }

    private func handleScene(_ phase: ScenePhase) {
        if phase == .inactive || phase == .background {
            LiveActivityCoordinator.shared.flushPendingStartsForBackground()
        }
        if phase == .active {
            schedule.refresh()
            _Concurrency.Task { await refreshSuggestions() }
            _Concurrency.Task { await refreshDesktopBadgeIfNeeded() }
        }
        if phase == .background {
            _Concurrency.Task {
                await BackgroundRunManager.shared.runProtected(
                    name: "crabagent-bg-housekeeping",
                    title: "整理对话记忆与归档",
                    enableContinuedProcessing: false,
                    notifyOnBackgroundCompletion: false
                ) {
                    await model.runMemoryExtraction()
                    await model.runAutoArchive()
                }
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
        let followUps = model.activeConversations.filter { model.isFollowUp($0.id) }.map {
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
            .filter { model.isFollowUp($0.id) }
            .map { Briefing.FollowUpRef(conversationID: $0.id, title: $0.title) }
        let when = whenLine(for: suggestion)
        let whereLine = whereLine(for: suggestion)
        let local = Briefing.LocalBrief(item: item, relatedFollowUps: related, whenLine: when, whereLine: whereLine)
        briefings.open(local, id: id)
        showBriefing = true
    }

    private func openBriefing(for event: SystemSchedule.Entry) {
        let item = Briefing.Item(
            title: event.title,
            start: event.start,
            end: event.end,
            location: event.location,
            kind: .event,
            hasDetail: schedule.mode == .detailed
        )
        let related = model.activeConversations
            .filter { model.isFollowUp($0.id) }
            .map { Briefing.FollowUpRef(conversationID: $0.id, title: $0.title) }
        let zh = Locale(identifier: "zh_CN")
        let when: String
        if event.isAllDay {
            when = TodayView.formatDaySectionTitle(event.start, relativeTo: schedule.day) + " · 全天"
        } else {
            let dayPart = TodayView.formatDaySectionTitle(event.start, relativeTo: schedule.day)
            let timePart = event.start.formatted(Date.FormatStyle().hour().minute().locale(zh))
                + "–" + event.end.formatted(Date.FormatStyle().hour().minute().locale(zh))
            when = "\(dayPart) \(timePart)"
        }
        let local = Briefing.LocalBrief(item: item, relatedFollowUps: related, whenLine: when, whereLine: event.location)
        briefings.open(local, id: "event:\(event.id)")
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

    /// Route a pending desktop deep-link or pairing QR once the UI exists.
    private func drainDesktopLinkIfReady() {
        guard ready else { return }
        if let pair = DesktopLinkInbox.takePair() {
            tab = .desktop
            pendingDesktopPair = pair
        }
        if let pending = DesktopLinkInbox.take() {
            tab = .desktop
            pendingDesktopNav = pending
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
            ProfileView(
                addRequest: profileAddingRequested,
                onSearch: { showingSearch = true },
                onUseSkill: { skill in
                    tab = .chat
                    prefillDraft = "请使用「\(skill.name)」技能帮我："
                },
                onAskWithDraft: { draft in
                    tab = .chat
                    prefillDraft = draft
                },
                onOpenConversation: continueChat
            )
                .navigationDestination(for: PersonalPage.self) { page in
                    switch page {
                    case .memories(let search, let includeSensitive):
                        MemoryPanelView(
                            initialSearch: search ?? "",
                            includeSensitiveOnOpen: includeSensitive,
                            onOpenConversation: continueChat
                        )
                    case .artifacts:
                        ArtifactPanelView()
                    case .skills(let search):
                        SkillsPanelView(
                            initialSearch: search ?? "",
                            onUseSkill: { skill in
                                tab = .chat
                                prefillDraft = "请使用「\(skill.name)」技能帮我："
                            }
                        )
                    case .notes(let id):
                        NotesPanelView(initialNoteID: id, onAskAssistant: { draft in
                            tab = .chat
                            prefillDraft = draft
                        })
                    }
                }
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
