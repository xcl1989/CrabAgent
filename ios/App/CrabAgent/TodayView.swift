import AgentCore
import SwiftUI
import UIKit
import WidgetKit
import WorkStore

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(SystemSchedule.self) private var schedule
    @Environment(SystemContacts.self) private var contacts
    @Environment(SystemLocation.self) private var location
    @Environment(SuggestionCenter.self) private var suggestions
    let onChat: () -> Void
    let onContinue: (String) -> Void
    let onMemories: () -> Void
    let onNotes: (String?) -> Void
    let onSettings: () -> Void
    var onOpenProviders: (() -> Void)? = nil
    var onOpenDesktop: (() -> Void)? = nil
    var onOpenDesktopTarget: ((DesktopLinkInbox.Pending) -> Void)? = nil
    let onOpenSuggestion: (String) -> Void
    let onOpenEvent: (SystemSchedule.Entry) -> Void
    let onTellAssistant: () -> Void
    let onSearch: () -> Void
    var onConsumePrefill: (() -> Void)? = nil
    var onConsumeOpenTodo: (() -> Void)? = nil
    @State private var addReminder = false
    @State private var showVoiceNote = false
    @State private var showSnapOrganize = false
    @State private var showWeeklyReview = false
    @State private var showFullSchedule = false
    @State private var morningBriefing: MorningBriefing?
    @State private var briefingError: String?
    @State private var loadingBriefing = false
    @State private var pending = 0
    @State private var notice: String?
    @State private var noticeDismissTask: _Concurrency.Task<Void, Never>?
    @State private var workErrorMessage: String?
    @State private var showingNewTodo = false
    @State private var editingTodo: Todo?
    @State private var deletingTodo: Todo?
    @State private var showCompletedTodos = false
    @State private var undoCompletedTodo: Todo?
    @State private var undoDismissTask: _Concurrency.Task<Void, Never>?
    @AppStorage("onboardingCardDismissed") private var dismissedOnboarding = false
    /// Set by the owner (e.g. from a briefing "加提醒"); consumed once.
    var prefillReminder: ReminderDraft? = nil
    /// Bumped by `crabagent://voice` from Control Center / Widget.
    var openVoiceRequest: Int = 0
    /// Deep-link from Search to open a specific standalone todo.
    var openTodoID: String? = nil
    @State private var pendingPrefill: ReminderDraft?

    private var needsOnboarding: Bool {
        !dismissedOnboarding && !model.canChat && !model.desktops.hasDesktop && !model.desktop.isPaired
    }

    private var suggestionHasMemoryInbox: Bool {
        suggestions.current.prefix(4).contains {
            if case .memoryInbox = $0 { return true }
            return false
        }
    }

    /// Open todos from the store (follow-ups first). Re-reads on every
    /// todo mutation through `todoRevision`.
    private var todos: [Todo] { model.openTodos }
    private var recent: [Conversation] {
        let followed = Set(todos.compactMap(\.conversationID))
        return Array(model.activeConversations.filter {
            !followed.contains($0.id) && ($0.lastMessageSeq > 0 || !$0.documentIDs.isEmpty)
        }.prefix(3))
    }
    private var hasWork: Bool { !todos.isEmpty || !recent.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    header
                    if needsOnboarding {
                        onboardingCard
                    }
                    TodayResumeCard(
                        onOpenDesktop: { onOpenDesktop?() },
                        onOpenTask: { pending in
                            if let onOpenDesktopTarget {
                                onOpenDesktopTarget(pending)
                            } else {
                                onOpenDesktop?()
                            }
                        }
                    )
                    if let briefing = morningBriefing, !briefing.insights.isEmpty {
                        morningBriefingCard(briefing)
                    } else if model.canChat && (todos.count + recent.count >= 2) {
                        morningBriefingTrigger
                    }
                    if WeeklyReviewService.isFridayAfternoon() {
                        weeklyReviewCard
                    }
                    scheduleCard
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        spacing: 10
                    ) {
                        shortcuts
                    }
                    if let notice {
                        HStack {
                            Label(notice, systemImage: "checkmark.circle.fill")
                                .font(.subheadline).foregroundStyle(.teal)
                                .accessibilityIdentifier("reminder-saved")
                            Spacer()
                            Button { self.notice = nil } label: {
                                Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !suggestions.current.isEmpty { suggestionList }
                    workSection
                    if pending > 0 && !suggestionHasMemoryInbox {
                        Button(action: onMemories) {
                            Label("\(pending) 条记忆待确认", systemImage: "checkmark.bubble")
                                .frame(minHeight: 44)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background {
                LinearGradient(colors: [.teal.opacity(0.11), Color(uiColor: .systemGroupedBackground)],
                               startPoint: .topLeading, endPoint: .center).ignoresSafeArea()
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { schedule.refresh(); await refreshInbox() }
            .task(id: model.memoryRevision) { await refreshInbox() }
            .task(id: model.todoRevision) { syncWidgetSnapshot() }
            .task { await loadMorningBriefing(force: false) }
            .onChange(of: openVoiceRequest) { _, v in if v > 0 { showVoiceNote = true } }
            .onChange(of: openTodoID) { _, id in
                guard let id else { return }
                if let todo = model.openTodos.first(where: { $0.id == id }) {
                    editingTodo = todo
                } else if let done = model.recentCompletedTodos.first(where: { $0.id == id }) {
                    showCompletedTodos = true
                    editingTodo = done
                }
                onConsumeOpenTodo?()
            }
            .alert(workErrorMessage ?? "操作失败", isPresented: Binding(get: { workErrorMessage != nil }, set: { if !$0 { workErrorMessage = nil } })) {
                Button("好", role: .cancel) {}
            }
            .confirmationDialog(
                "删除这条待办？",
                isPresented: Binding(get: { deletingTodo != nil }, set: { if !$0 { deletingTodo = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除待办", role: .destructive) {
                    if let todo = deletingTodo {
                        _Concurrency.Task {
                            if !(await model.deleteTodo(todo.id)) {
                                workErrorMessage = "没有删除待办，请稍后再试。"
                            }
                        }
                    }
                    deletingTodo = nil
                }
                Button("取消", role: .cancel) { deletingTodo = nil }
            } message: {
                Text(deletingTodo?.title ?? "")
            }
            .onChange(of: prefillReminder) { _, draft in
                if let draft {
                    pendingPrefill = draft
                    addReminder = true
                }
            }
            .sheet(isPresented: $showVoiceNote) {
                VoiceNoteSheet()
            }
            .sheet(isPresented: $showSnapOrganize) {
                SnapOrganizeSheet()
            }
            .sheet(isPresented: $showWeeklyReview) {
                WeeklyReviewSheet()
            }
            .sheet(isPresented: $showFullSchedule) {
                ScheduleDetailSheet(
                    onOpenEvent: { event in
                        showFullSchedule = false
                        onOpenEvent(event)
                    },
                    onManage: {
                        showFullSchedule = false
                        onSettings()
                    }
                )
            }
            .sheet(isPresented: $addReminder, onDismiss: {
                pendingPrefill = nil
                onConsumePrefill?()
            }) {
                ReminderEditor(initialTitle: pendingPrefill?.title ?? "", initialDue: pendingPrefill?.due ?? .now.addingTimeInterval(3600)) { draft in
                    pendingPrefill = nil
                    onConsumePrefill?()
                    showTransientNotice("已添加提醒：\(draft.title)")
                    addReminder = false
                }
            }
            .sheet(isPresented: $showingNewTodo) {
                TodoEditorSheet(todo: nil)
            }
            .sheet(item: $editingTodo) { todo in
                TodoEditorSheet(todo: todo)
            }
            .overlay(alignment: .bottom) {
                if let undoTodo = undoCompletedTodo {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.teal)
                        Text("已完成「\(undoTodo.title)」")
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("撤销") {
                            undoDismissTask?.cancel()
                            undoCompletedTodo = nil
                            _Concurrency.Task {
                                if !(await model.completeTodo(undoTodo.id, false)) {
                                    workErrorMessage = "没有恢复待办，请稍后再试。"
                                }
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.teal)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: undoCompletedTodo?.id)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text(schedule.day.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("今天").font(.system(.largeTitle, design: .serif, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("看看安排，接着做手头的事。").foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(Theme.cardBackground, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索")
            .accessibilityIdentifier("today-search")
        }
    }

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Label("欢迎使用 CrabAgent", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.teal)
                Spacer()
                Button {
                    dismissedOnboarding = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭引导")
            }
            Text("连上任意模型即可随时对话、语音整理待办；扫码配对电脑还能远程交办与审批桌面任务。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                if let onOpenProviders {
                    Button {
                        onOpenProviders()
                    } label: {
                        Label("配置 AI 模型", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                }
                if let onOpenDesktop {
                    Button {
                        onOpenDesktop()
                    } label: {
                        Label("连接电脑", systemImage: "desktopcomputer")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .themeCard(inset: 16)
    }

    private func showTransientNotice(_ text: String) {
        noticeDismissTask?.cancel()
        notice = text
        noticeDismissTask = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(4))
            guard !_Concurrency.Task.isCancelled else { return }
            if notice == text { notice = nil }
        }
    }

    private var workSection: some View {
        let completed = model.recentCompletedTodos
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("继续处理").themeSectionTitle()
                Spacer()
                Button {
                    showingNewTodo = true
                } label: {
                    Label("记待办", systemImage: "plus.circle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.teal)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today-add-todo")
            }
            if !hasWork {
                Text("点右上角「记待办」、用语音速记，或在对话里标记跟进，要做的事会出现在这里。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .themeCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(todos.enumerated()), id: \.element.id) { index, todo in
                        if index > 0 { Divider().padding(.leading, 48) }
                        todoRow(todo)
                    }
                    if !recent.isEmpty {
                        if !todos.isEmpty { Divider() }
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                            if index > 0 || !todos.isEmpty { Divider().padding(.leading, 48) }
                            workRow(item, marked: false)
                        }
                    }
                }
                .themeCard(inset: 0)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }

            if !completed.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showCompletedTodos.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Text("已完成（\(completed.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Image(systemName: showCompletedTodos ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showCompletedTodos {
                        VStack(spacing: 0) {
                            ForEach(Array(completed.enumerated()), id: \.element.id) { idx, item in
                                if idx > 0 { Divider().padding(.leading, 48) }
                                HStack(spacing: 12) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.teal.opacity(0.7))
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.subheadline)
                                            .strikethrough()
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        if let doneAt = item.completedAt {
                                            Text(doneAt, style: .relative)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    Spacer()
                                    Button("恢复") {
                                        _Concurrency.Task { _ = await model.completeTodo(item.id, false) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.teal)
                                    .padding(.horizontal, 8)
                                    .frame(minHeight: 36)
                                    .contentShape(Rectangle())
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .contextMenu {
                                    Button {
                                        _Concurrency.Task { _ = await model.completeTodo(item.id, false) }
                                    } label: { Label("重新打开", systemImage: "arrow.uturn.backward") }
                                    Button(role: .destructive) {
                                        deletingTodo = item
                                    } label: { Label("删除", systemImage: "trash") }
                                }
                            }
                        }
                        .themeCard(inset: 0)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    }
                }
            }
        }
    }

    private func todoRow(_ todo: Todo) -> some View {
        HStack(spacing: 12) {
            Group {
                if let conversationID = todo.conversationID {
                    Button { onContinue(conversationID) } label: {
                        todoLabel(todo, icon: "flag.fill", tint: .orange)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { editingTodo = todo } label: {
                        todoLabel(todo, icon: todo.source == .voice ? "waveform" : "circle", tint: .teal)
                    }
                    .buttonStyle(.plain)
                }
            }
            .disabled(todo.conversationID != nil && model.isRunning && todo.conversationID != model.activeConversationID)
            Button {
                completeTodoWithUndo(todo)
            } label: {
                Image(systemName: "checkmark.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("完成待办：\(todo.title)")
            .padding(.trailing, 8)
        }
        .contextMenu {
            Button { editingTodo = todo } label: { Label("编辑待办", systemImage: "pencil") }
            if let cid = todo.conversationID {
                Button { onContinue(cid) } label: { Label("打开关联对话", systemImage: "bubble.left") }
            }
            Button { completeTodoWithUndo(todo) } label: { Label("标记完成", systemImage: "checkmark.circle") }
            Divider()
            Button(role: .destructive) {
                deletingTodo = todo
            } label: { Label("删除待办", systemImage: "trash") }
        }
    }

    private func completeTodoWithUndo(_ todo: Todo) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        _Concurrency.Task {
            if await model.completeTodo(todo.id, true) {
                undoDismissTask?.cancel()
                undoCompletedTodo = todo
                undoDismissTask = _Concurrency.Task {
                    try? await _Concurrency.Task.sleep(for: .seconds(5))
                    guard !_Concurrency.Task.isCancelled else { return }
                    if undoCompletedTodo?.id == todo.id {
                        undoCompletedTodo = nil
                    }
                }
            } else {
                workErrorMessage = "没有更新待办状态，请稍后再试。"
            }
        }
    }

    private func todoLabel(_ todo: Todo, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(todo.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 8) {
                    if let due = todo.dueAt {
                        Label(due.formatted(Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: "zh_CN"))), systemImage: "clock")
                            .foregroundStyle(due < .now ? .red : .secondary)
                    } else {
                        Text(todo.source == .voice ? "语音速记" : "待办").foregroundStyle(.secondary)
                    }
                }
                .font(.caption2)
            }
            Spacer()
            if todo.conversationID != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 56).contentShape(Rectangle())
    }

    private func workRow(_ item: Conversation, marked: Bool) -> some View {
        HStack(spacing: 12) {
            Button { onContinue(item.id) } label: {
                HStack(spacing: 12) {
                    Image(systemName: marked ? "flag.fill" : (item.documentIDs.isEmpty ? "bubble.left" : "doc.text"))
                        .foregroundStyle(marked ? .orange : .teal)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                        if let summary = item.summary, !summary.isEmpty, summary != item.title {
                            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            Text(item.lastActiveAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
                            TagRow(tags: item.tags, max: 2, compact: true)
                        }
                    }
                    Spacer()
                    if !marked { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isRunning && item.id != model.activeConversationID)
            if marked {
                Button {
                    _Concurrency.Task {
                        if !(await model.setFollowUp(item.id, marked: false)) {
                            workErrorMessage = "没有更新跟进状态，请稍后再试。"
                        }
                    }
                } label: {
                    Image(systemName: "checkmark.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("完成跟进：\(item.title)")
                .padding(.trailing, 8)
            }
        }
    }

    /// Shows what the engine decided *and* why, so it never reads as the
    /// assistant guessing. Each row has one obvious action.
    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("提醒我").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ForEach(suggestions.current.prefix(4)) { item in
                HStack(spacing: 12) {
                    Image(systemName: icon(for: item)).foregroundStyle(.orange).frame(width: 22)
                    Button {
                        if case .memoryInbox = item {
                            onMemories()
                        } else {
                            onOpenSuggestion(item.id)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(primary(item)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(secondary(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if case .event = item, suggestions.authorization == .denied {
                        Button("开通知") { openAppSettings() }.font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .contain)
            }
            if suggestions.current.count > 4 {
                Button {
                    onSettings()
                } label: {
                    Text("还有 \(suggestions.current.count - 4) 条，点此调整提醒方式")
                        .font(.caption)
                        .foregroundStyle(.teal)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func icon(for item: Suggestion) -> String {
        switch item {
        case .event: "calendar.badge.clock"
        case .followUp: "flag"
        case .memoryInbox: "checkmark.bubble"
        }
    }

    private func primary(_ item: Suggestion) -> String {
        switch item {
        case .event(_, let title, let start, _):
            return "\(title) · \(start.formatted(Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: "zh_CN"))))"
        case .followUp(_, let title, _): return "跟进：\(title)"
        case .memoryInbox(let count): return "\(count) 条记忆等你确认"
        }
    }

    private func secondary(_ item: Suggestion) -> String {
        switch item {
        case .event(_, _, _, let location): return location?.isEmpty == false ? location! : "到时会提醒你" + (suggestions.authorization == .denied ? "（通知已关闭）" : "")
        case .followUp(_, _, let last): return "上次处理是 " + last.formatted(Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: "zh_CN"))) + "，接着做吧"
        case .memoryInbox: return "确认后助手才会记住并使用"
        }
    }

    private var shortcuts: some View {
        Group {
            shortcut("语音速记", icon: "waveform.badge.mic", action: { showVoiceNote = true })
            shortcut("拍一拍整理", icon: "camera.viewfinder", action: { showSnapOrganize = true })
            shortcut("记个提醒", icon: "bell.badge", action: { notice = nil; addReminder = true })
            shortcut("交给助手", icon: "bubble.left", action: onChat)
        }
    }

    private func shortcut(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 12)
                .foregroundStyle(.primary)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain).fixedSize(horizontal: false, vertical: true)
    }

    private var scheduleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Label("今日日程", systemImage: "calendar").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if schedule.state == .ready {
                    if schedule.mode == .basic {
                        Button("显示详情") { schedule.setMode(.detailed) }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.teal)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("schedule-show-details")
                    }
                    Button("管理", action: onSettings).font(.subheadline)
                        .frame(minHeight: 44).accessibilityLabel("管理日历显示")
                }
            }
            switch schedule.state {
            case .unconnected:
                Text("连接后可直接查看今天及未来几天的安排，提前做好准备。日程详情仅保存在本机。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(schedule.requestingCalendar ? "正在连接…" : "连接日历") {
                    _Concurrency.Task { await schedule.connectCalendar() }
                }.buttonStyle(.borderedProminent).tint(.teal).disabled(schedule.requestingCalendar)
            case .blocked:
                Text("没有日历读取权限。仍然可以记提醒或继续工作。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("打开系统设置") { openAppSettings() }.buttonStyle(.bordered)
            case .ready:
                Picker("日程范围", selection: Binding(
                    get: { schedule.horizon },
                    set: { schedule.setHorizon($0) }
                )) {
                    ForEach(SystemSchedule.Horizon.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("schedule-horizon-picker")

                scheduleContent
            }
        }
        .themeCard()
    }

    private static let maxInlineScheduleItems = 6

    @ViewBuilder
    private var scheduleContent: some View {
        let visible = schedule.visibleDays
        let totalItems = visible.reduce(0) { $0 + (schedule.mode == .basic ? $1.busy.count : $1.entries.count) }

        if totalItems == 0 {
            Text(emptyScheduleText)
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            let slices = slicedScheduleDays(from: visible, limit: Self.maxInlineScheduleItems)
            if schedule.horizon != .today, let first = visible.first, first.isEmpty {
                Text(schedule.mode == .basic ? "今天没有忙碌时段" : "今天没有日程")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(slices.enumerated()), id: \.element.bucket.id) { index, slice in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 8) {
                        if schedule.horizon != .today {
                            Text(daySectionTitle(for: slice.bucket.date))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(slice.bucket.isToday ? .teal : .secondary)
                        }
                        if schedule.mode == .basic {
                            ForEach(slice.busy, id: \.start) { slot in
                                Label("\(timeRange(start: slot.start, end: slot.end, on: slice.bucket.date)) · 忙碌", systemImage: "clock")
                                    .font(.subheadline)
                            }
                        } else {
                            ForEach(slice.entries) { event in
                                scheduleEventRow(event, on: slice.bucket.date)
                            }
                        }
                    }
                }
            }

            if totalItems > Self.maxInlineScheduleItems {
                Button { showFullSchedule = true } label: {
                    HStack {
                        Text("查看未来 7 天全部日程")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .foregroundStyle(.teal)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("schedule-show-all")
            }
        }

        if schedule.mode == .basic {
            Text("当前仅显示忙碌时段，点「显示详情」可查看具体内容与准备建议。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private struct ScheduleDaySlice {
        let bucket: SystemSchedule.DayBucket
        let busy: [BusyBlock]
        let entries: [SystemSchedule.Entry]
    }

    private func slicedScheduleDays(from buckets: [SystemSchedule.DayBucket], limit: Int) -> [ScheduleDaySlice] {
        var remaining = limit
        var result: [ScheduleDaySlice] = []
        for bucket in buckets where remaining > 0 {
            if schedule.mode == .basic {
                guard !bucket.busy.isEmpty else { continue }
                let take = Array(bucket.busy.prefix(remaining))
                remaining -= take.count
                result.append(ScheduleDaySlice(bucket: bucket, busy: take, entries: []))
            } else {
                guard !bucket.entries.isEmpty else { continue }
                let take = Array(bucket.entries.prefix(remaining))
                remaining -= take.count
                result.append(ScheduleDaySlice(bucket: bucket, busy: [], entries: take))
            }
        }
        return result
    }

    private var emptyScheduleText: String {
        switch (schedule.horizon, schedule.mode) {
        case (.today, .basic): return "今天没有忙碌时段。"
        case (.today, _): return "今天没有日程。"
        case (let horizon, .basic): return "未来 \(horizon.rawValue) 天没有忙碌时段。"
        case (let horizon, _): return "未来 \(horizon.rawValue) 天没有日程。"
        }
    }

    private func scheduleEventRow(_ event: SystemSchedule.Entry, on day: Date) -> some View {
        Button { onOpenEvent(event) } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(event.isAllDay ? "全天" : timeRange(start: event.start, end: event.end, on: day))
                        .font(.caption).foregroundStyle(.secondary)
                    if let location = event.location, !location.isEmpty {
                        Text(location).font(.caption).foregroundStyle(.secondary)
                    }
                    if !event.attendees.isEmpty {
                        Text(event.attendees.joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .privacySensitive()
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func daySectionTitle(for date: Date) -> String {
        Self.formatDaySectionTitle(date, relativeTo: schedule.day)
    }

    static func formatDaySectionTitle(_ date: Date, relativeTo anchor: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let zh = Locale(identifier: "zh_CN")
        let mdWeek = date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(zh))
        let startAnchor = calendar.startOfDay(for: anchor)
        let startDate = calendar.startOfDay(for: date)
        let diff = calendar.dateComponents([.day], from: startAnchor, to: startDate).day
        switch diff {
        case 0: return "今天 · \(mdWeek)"
        case 1: return "明天 · \(mdWeek)"
        case 2: return "后天 · \(mdWeek)"
        default: return mdWeek
        }
    }

    static func formatTimeRange(start: Date, end: Date, on day: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let format = Date.FormatStyle().hour().minute()
        let interval = calendar.dateInterval(of: .day, for: day)
        let startText = interval.map { start < $0.start } == true ? "00:00" : start.formatted(format)
        let endText = interval.map { end >= $0.end } == true ? "当日结束" : end.formatted(format)
        return "\(startText)–\(endText)"
    }

    private func timeRange(start: Date, end: Date, on day: Date? = nil) -> String {
        Self.formatTimeRange(start: start, end: end, on: day ?? schedule.day)
    }

    private var morningBriefingTrigger: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Label("今日洞察", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                    Text("跨日程、待办、笔记和近 3 天对话提炼今天最该关注的事。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loadingBriefing {
                    ProgressView()
                } else {
                    Button("生成") { _Concurrency.Task { await loadMorningBriefing(force: true) } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
            if let briefingError {
                Text(briefingError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .themeCard(inset: 14)
    }

    private func morningBriefingCard(_ briefing: MorningBriefing) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("今日洞察", systemImage: "sparkles").font(.headline).foregroundStyle(.teal)
                Spacer()
                if loadingBriefing {
                    ProgressView().controlSize(.small)
                } else {
                    Button { _Concurrency.Task { await loadMorningBriefing(force: true) } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("刷新今日洞察")
                }
            }
            if let briefingError {
                Text(briefingError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ForEach(briefing.insights) { insight in
                let tappable = insight.targetKind != .none
                Group {
                    if tappable {
                        Button { openInsight(insight) } label: {
                            HStack(alignment: .center, spacing: 8) {
                                insightText(insight)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.teal.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        insightText(insight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .themeCard(inset: 14)
    }

    private func insightText(_ insight: MorningBriefing.Insight) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(insight.headline).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            if !insight.rationale.isEmpty {
                Text(insight.rationale).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var weeklyReviewCard: some View {
        Button { showWeeklyReview = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass").font(.title3).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("生成本周周报").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("自动汇总本周待办、笔记与对话要点，一键导出。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .themeCard(inset: 14)
        }
        .buttonStyle(.plain)
    }

    private func openInsight(_ insight: MorningBriefing.Insight) {
        switch insight.targetKind {
        case .conversation:
            if let id = insight.targetID { onContinue(id) }
        case .note:
            onNotes(insight.targetID)
        case .todo:
            if let id = insight.targetID, let todo = model.openTodos.first(where: { $0.id == id }) {
                if let cid = todo.conversationID {
                    onContinue(cid)
                } else {
                    editingTodo = todo
                }
            }
        default:
            break
        }
    }

    private func loadMorningBriefing(force: Bool) async {
        guard model.canChat, !loadingBriefing else { return }
        loadingBriefing = true
        if force { briefingError = nil }
        defer { loadingBriefing = false }
        let scheduleLines: [String]
        if schedule.state == .ready {
            let lookaheadDays = Array(schedule.days.prefix(3))
            if schedule.mode == .detailed {
                var lines: [String] = []
                for bucket in lookaheadDays {
                    let dayLabel = Self.formatDaySectionTitle(bucket.date, relativeTo: schedule.day)
                    for e in bucket.entries {
                        let time = e.isAllDay ? "全天" : timeRange(start: e.start, end: e.end, on: bucket.date)
                        let loc = e.location.map { " @ \($0)" } ?? ""
                        lines.append("\(dayLabel) \(time) \(e.title)\(loc)")
                        if lines.count >= 10 { break }
                    }
                    if lines.count >= 10 { break }
                }
                scheduleLines = lines
            } else if schedule.mode == .basic {
                var lines: [String] = []
                for bucket in lookaheadDays {
                    let dayLabel = Self.formatDaySectionTitle(bucket.date, relativeTo: schedule.day)
                    for slot in bucket.busy {
                        lines.append("\(dayLabel) \(timeRange(start: slot.start, end: slot.end, on: bucket.date)) 忙碌时段")
                        if lines.count >= 10 { break }
                    }
                    if lines.count >= 10 { break }
                }
                scheduleLines = lines
            } else {
                scheduleLines = []
            }
        } else {
            scheduleLines = []
        }
        if let result = await model.generateMorningBriefing(
            scheduleLines: scheduleLines,
            locationLabel: location.cachedDisplayLabel,
            force: force
        ) {
            morningBriefing = result
            briefingError = nil
        } else if force {
            briefingError = "信息来源还不够丰富（需至少包含日程/待办/笔记/近期对话中的两类），或模型暂不可用。"
        }
    }

    private func syncWidgetSnapshot() {
        let link = model.desktops.activeLink
        let online: Bool = {
            if case .reachable = link?.reachability, link?.config != nil { return true }
            return false
        }()
        let snap = WidgetSnapshot(
            todos: model.openTodos.prefix(6).map { .init(id: $0.id, title: $0.title, dueAt: $0.dueAt) },
            desktopName: model.desktops.active?.name,
            desktopOnline: online,
            openDesktopTasks: link?.tasks.filter { $0.source != "email" && $0.isOpen }.count ?? 0,
            pendingApprovals: link?.requests.count ?? 0
        )
        WidgetSnapshotStore.save(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func refreshInbox() async {
        pending = await model.memories.all().filter { $0.confidence == .pending && !$0.archived }.count
    }
}

struct ReminderEditor: View {
    @Environment(SystemSchedule.self) private var schedule
    @Environment(SuggestionCenter.self) private var suggestions
    @Environment(\.dismiss) private var dismiss
    let onSaved: (ReminderDraft) -> Void
    @State private var title: String
    @State private var due: Date
    init(initialTitle: String = "", initialDue: Date = .now.addingTimeInterval(3600), onSaved: @escaping (ReminderDraft) -> Void) {
        self.onSaved = onSaved
        _title = State(initialValue: initialTitle)
        _due = State(initialValue: initialDue)
    }
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var needsSettings = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("提醒我做什么", text: $title).accessibilityIdentifier("reminder-title")
                    DatePicker("提醒时间", selection: $due, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text("保存到 iPhone「提醒事项」，由系统提醒。不需要配置 AI。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                        if needsSettings { Button("打开系统设置") { openAppSettings() } }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("记个提醒").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "正在保存…" : "保存") { save() }
                        .disabled(saving || ReminderDraft(title: title, due: due) == nil)
                        .accessibilityIdentifier("save-reminder")
                }
            }
        }.interactiveDismissDisabled(saving)
    }

    private func save() {
        guard !saving, let draft = ReminderDraft(title: title, due: due) else { return }
        saving = true
        errorMessage = nil
        needsSettings = false
        _Concurrency.Task {
            defer { saving = false }
            do { try await schedule.addReminderFromUI(draft); onSaved(draft) }
            catch {
                errorMessage = error.localizedDescription
                if let failure = error as? SystemSchedule.Failure, case .reminderPermission = failure {
                    needsSettings = true
                }
            }
        }
    }
}

struct ScheduleDetailSheet: View {
    @Environment(SystemSchedule.self) private var schedule
    @Environment(\.dismiss) private var dismiss
    let onOpenEvent: (SystemSchedule.Entry) -> Void
    let onManage: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if schedule.mode == .basic {
                    Section {
                        HStack {
                            Text("当前仅显示忙碌时段")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("显示详情") { schedule.setMode(.detailed) }
                                .font(.subheadline.weight(.semibold))
                                .tint(.teal)
                        }
                    }
                }
                let nonEmptyDays = schedule.days.filter { !$0.isEmpty }
                if nonEmptyDays.isEmpty {
                    Section {
                        Text(schedule.mode == .basic ? "未来 7 天没有忙碌时段。" : "未来 7 天没有日程。")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(nonEmptyDays) { bucket in
                        Section(TodayView.formatDaySectionTitle(bucket.date, relativeTo: schedule.day)) {
                            if schedule.mode == .basic {
                                ForEach(bucket.busy, id: \.start) { slot in
                                    Label("\(TodayView.formatTimeRange(start: slot.start, end: slot.end, on: bucket.date)) · 忙碌", systemImage: "clock")
                                        .font(.subheadline)
                                }
                            } else {
                                ForEach(bucket.entries) { event in
                                    Button { onOpenEvent(event) } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(event.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                Text(event.isAllDay ? "全天" : TodayView.formatTimeRange(start: event.start, end: event.end, on: bucket.date))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                if let location = event.location, !location.isEmpty {
                                                    Text(location).font(.caption).foregroundStyle(.secondary)
                                                }
                                                if !event.attendees.isEmpty {
                                                    Text(event.attendees.joined(separator: "、"))
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .privacySensitive()
                                            Spacer(minLength: 6)
                                            Image(systemName: "chevron.right")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .padding(.top, 4)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .refreshable { schedule.refresh() }
            .navigationTitle("未来 7 天日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("管理", action: onManage) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

@MainActor func openAppSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}

private struct TodoEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let todo: Todo?

    @State private var title: String
    @State private var notes: String
    @State private var hasDue: Bool
    @State private var dueAt: Date
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false

    init(todo: Todo?) {
        self.todo = todo
        _title = State(initialValue: todo?.title ?? "")
        _notes = State(initialValue: todo?.notes ?? "")
        _hasDue = State(initialValue: todo?.dueAt != nil)
        _dueAt = State(initialValue: todo?.dueAt ?? Date().addingTimeInterval(3600))
    }

    private var isDirty: Bool {
        if let todo {
            return title != todo.title || notes != todo.notes || hasDue != (todo.dueAt != nil)
        }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || hasDue
    }

    private var canSave: Bool {
        !saving && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("事项") {
                    TextField("要做什么", text: $title)
                        .accessibilityIdentifier("todo-editor-title")
                    TextField("备注（可选）", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("截止时间") {
                    Toggle("设置截止时间", isOn: $hasDue)
                        .tint(.teal)
                    if hasDue {
                        DatePicker("时间", selection: $dueAt, displayedComponents: [.date, .hourAndMinute])
                    }
                }
                if let saveError {
                    Section {
                        Label(saveError, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                if todo != nil {
                    Section {
                        Button("删除待办", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(saving || isDirty)
            .navigationTitle(todo == nil ? "新建待办" : "编辑待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if isDirty { confirmingDiscard = true } else { dismiss() }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        _Concurrency.Task { await save() }
                    }
                    .disabled(!canSave)
                }
            }
            .confirmationDialog("放弃未保存的待办？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .confirmationDialog("删除这条待办？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除待办", role: .destructive) {
                    if let todo {
                        _Concurrency.Task {
                            if await model.deleteTodo(todo.id) {
                                dismiss()
                            } else {
                                saveError = "删除失败，请重试。"
                            }
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok: Bool
        if let todo {
            ok = await model.updateTodo(
                id: todo.id,
                title: trimmed,
                notes: trimmedNotes,
                dueAt: hasDue ? dueAt : nil,
                clearDue: !hasDue
            )
        } else {
            let item = Todo(
                title: trimmed,
                notes: trimmedNotes,
                dueAt: hasDue ? dueAt : nil,
                source: .manual
            )
            ok = await model.addTodo(item) != nil
        }
        if ok {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
        } else {
            saveError = "保存失败，请稍后重试。"
        }
    }
}
