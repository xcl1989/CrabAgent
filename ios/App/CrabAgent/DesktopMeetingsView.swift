import AgentCore
import SwiftUI
import UIKit
import WorkStore

/// Full meeting assistant detail view on iOS backed by desktop `/api/meetings/{id}`:
/// view structured minutes, synthesize/refresh with templates, turn action items into
/// desktop tasks or local iPhone todos, save key decisions to desktop memory, ask the
/// meeting copilot, and append transcript notes.
struct DesktopMeetingDetailView: View {
    @Environment(AppModel.self) private var model
    let initialMeeting: DesktopMeeting
    let desktopID: UUID?

    @State private var meeting: DesktopMeeting
    @State private var loading = true
    @State private var analyzing = false
    @State private var creatingTasks = false
    @State private var savingMemory = false
    @State private var selectedTemplate: DesktopMeetingTemplate
    @State private var questionDraft = ""
    @State private var asking = false
    @State private var qaHistory: [(id: UUID, q: String, a: String)] = []
    @State private var showingImportSheet = false
    @State private var importText = ""
    @State private var importing = false
    @State private var showTranscript = false
    @State private var notice: String?
    @State private var error: String?

    init(meeting: DesktopMeeting, desktopID: UUID?) {
        self.initialMeeting = meeting
        self.desktopID = desktopID
        _meeting = State(initialValue: meeting)
        _selectedTemplate = State(initialValue: DesktopMeetingTemplate(rawValue: meeting.template) ?? .general)
    }

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    private var unlinkedActionItems: [DesktopMeetingActionItem] {
        meeting.minutes.actionItems.filter { $0.taskID == nil }
    }

    var body: some View {
        List {
            headerSection
            if let notice {
                Section {
                    HStack {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.teal)
                        Spacer()
                        Button("关闭") { self.notice = nil }.font(.caption)
                    }
                }
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            minutesActionsSection

            if !meeting.minutes.isEmpty {
                if !meeting.minutes.summary.isEmpty {
                    Section("核心摘要") {
                        MarkdownMessageView(text: meeting.minutes.summary, desktopLink: link)
                    }
                }
                if !meeting.minutes.decisions.isEmpty {
                    decisionsSection
                }
                if !meeting.minutes.actionItems.isEmpty {
                    actionItemsSection
                }
                if !meeting.minutes.highlights.isEmpty {
                    Section("关键亮点") {
                        ForEach(meeting.minutes.highlights, id: \.self) { line in
                            Label(line, systemImage: "sparkles")
                                .font(.subheadline)
                        }
                    }
                }
                if !meeting.minutes.openQuestions.isEmpty {
                    Section("待确认问题") {
                        ForEach(meeting.minutes.openQuestions, id: \.self) { q in
                            Label(q, systemImage: "questionmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            } else if !loading {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("尚未生成结构化纪要")
                            .font(.subheadline.weight(.medium))
                        Text(meeting.notes.isEmpty
                             ? "先导入会议记录或逐字稿，再点击下方按钮生成纪要。"
                             : "已有 \(meeting.notes.count) 条会议记录，点击「AI 生成纪要」提炼摘要、决策与行动项。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            copilotSection
            transcriptSection
        }
        .navigationTitle(meeting.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingImportSheet = true
                    } label: {
                        Label("补充/导入逐字稿", systemImage: "doc.badge.plus")
                    }
                    Button {
                        UIPasteboard.general.string = formattedMarkdownSummary()
                        notice = "已复制纪要 Markdown 到剪贴板"
                    } label: {
                        Label("复制纪要 Markdown", systemImage: "doc.on.doc")
                    }
                    .disabled(meeting.minutes.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showingImportSheet) {
            NavigationStack {
                Form {
                    Section {
                        TextField("粘贴会议记录、要点或逐字稿…", text: $importText, axis: .vertical)
                            .lineLimit(6...16)
                    } header: {
                        Text("补充内容")
                    } footer: {
                        Text("导入后会追加到本场会议的记录中，可随后重新生成完整纪要。")
                    }
                }
                .navigationTitle("导入会议内容")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showingImportSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(importing ? "导入中…" : "导入") {
                            _Concurrency.Task { await runImport() }
                        }
                        .disabled(importing || importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(meeting.templateDisplayName)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                    if let dur = meeting.formattedDuration {
                        Label(dur, systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(meeting.notes.isEmpty ? meeting.noteCount : meeting.notes.count) 条记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !meeting.participants.isEmpty {
                    Label(meeting.participants.joined(separator: "、"), systemImage: "person.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !meeting.workspace.isEmpty {
                    Text(meeting.workspace)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var minutesActionsSection: some View {
        Section("纪要操作") {
            Picker("纪要模板", selection: $selectedTemplate) {
                ForEach(DesktopMeetingTemplate.allCases) { tpl in
                    Text(tpl.displayName).tag(tpl)
                }
            }
            Button {
                _Concurrency.Task { await runAnalyze() }
            } label: {
                HStack {
                    if analyzing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(analyzing ? "桌面端正在生成纪要…" : (meeting.minutes.isEmpty ? "AI 生成结构化纪要" : "按所选模板重新生成纪要"))
                }
            }
            .disabled(analyzing || (meeting.notes.isEmpty && meeting.noteCount == 0))
        }
    }

    private var decisionsSection: some View {
        Section {
            ForEach(meeting.minutes.decisions, id: \.self) { decision in
                Label(decision, systemImage: "checkmark.seal.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            Button {
                _Concurrency.Task { await saveDecisionsToMemory() }
            } label: {
                HStack {
                    if savingMemory { ProgressView().controlSize(.small) }
                    else { Image(systemName: "brain.head.profile") }
                    Text(savingMemory ? "正在写入桌面记忆…" : "将关键决策存入桌面记忆")
                }
                .font(.footnote.weight(.medium))
            }
            .disabled(savingMemory)
        } header: {
            Text("关键决策 · \(meeting.minutes.decisions.count)")
        }
    }

    private var actionItemsSection: some View {
        Section {
            ForEach(meeting.minutes.actionItems) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.taskID != nil ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.taskID != nil ? .green : .teal)
                            .font(.subheadline)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                            if !item.description.isEmpty {
                                Text(item.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 8) {
                                if !item.assignee.isEmpty {
                                    Label(item.assignee, systemImage: "person")
                                }
                                if !item.deadline.isEmpty {
                                    Label(item.deadline, systemImage: "calendar")
                                }
                                if let tid = item.taskID {
                                    Text("桌面任务 #\(tid)")
                                        .foregroundStyle(.green)
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            _Concurrency.Task { await addLocalTodo(from: item) }
                        } label: {
                            Image(systemName: "plus.circle")
                                .foregroundStyle(.teal)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("添加到手机待办")
                    }
                }
                .padding(.vertical, 2)
            }

            if !unlinkedActionItems.isEmpty {
                Button {
                    _Concurrency.Task { await createDesktopTasks() }
                } label: {
                    HStack {
                        if creatingTasks { ProgressView().controlSize(.small) }
                        else { Image(systemName: "checklist.checked") }
                        Text(creatingTasks ? "创建中…" : "一键转为桌面任务（\(unlinkedActionItems.count) 项）")
                    }
                    .font(.footnote.weight(.medium))
                }
                .disabled(creatingTasks)
            }
        } header: {
            Text("行动项 · \(meeting.minutes.actionItems.count)")
        } footer: {
            Text("点击每条右侧「+」可加入手机「今天」待办；或一键转为桌面任务。")
        }
    }

    private var copilotSection: some View {
        Section("会后追问（Copilot）") {
            ForEach(qaHistory, id: \.id) { pair in
                VStack(alignment: .leading, spacing: 6) {
                    Text("Q: \(pair.q)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.teal)
                    MarkdownMessageView(text: pair.a, desktopLink: link)
                }
                .padding(.vertical, 4)
            }
            HStack(spacing: 8) {
                TextField("针对这场会议提问（如：下周谁负责接口联调？）", text: $questionDraft, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.subheadline)
                Button {
                    _Concurrency.Task { await askCopilot() }
                } label: {
                    if asking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.teal)
                    }
                }
                .buttonStyle(.plain)
                .disabled(asking || questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var transcriptSection: some View {
        Section {
            DisclosureGroup("会议逐字稿与笔记（\(meeting.notes.count)）", isExpanded: $showTranscript) {
                if meeting.notes.isEmpty {
                    Text("暂无记录，点击右上角「补充/导入逐字稿」添加。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(meeting.notes) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(line.speaker.isEmpty ? (line.channel == "me" ? "我" : "记录") : line.speaker)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.teal)
                                if !line.timestamp.isEmpty {
                                    Text(line.timestamp)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Text(line.content)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            let fresh = try await link.fetchMeeting(id: meeting.id)
            meeting = fresh
            selectedTemplate = DesktopMeetingTemplate(rawValue: fresh.template) ?? .general
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runAnalyze() async {
        analyzing = true
        defer { analyzing = false }
        error = nil
        notice = nil
        do {
            if selectedTemplate.rawValue != meeting.template {
                meeting = try await link.updateMeeting(id: meeting.id, template: selectedTemplate.rawValue)
            }
            let resp = try await link.analyzeMeeting(id: meeting.id, mode: "full")
            meeting = resp.meeting
            notice = "已更新会议纪要"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runImport() async {
        let text = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        importing = true
        defer { importing = false }
        error = nil
        do {
            let resp = try await link.importMeetingTranscript(id: meeting.id, text: text)
            meeting = resp.meeting
            importText = ""
            showingImportSheet = false
            notice = "已导入 \(resp.importedCount) 条记录"
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func askCopilot() async {
        let q = questionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        asking = true
        defer { asking = false }
        error = nil
        do {
            let answer = try await link.askMeetingCopilot(id: meeting.id, question: q)
            qaHistory.append((UUID(), q, answer))
            questionDraft = ""
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func createDesktopTasks() async {
        creatingTasks = true
        defer { creatingTasks = false }
        error = nil
        do {
            let resp = try await link.createTasksFromMeeting(id: meeting.id)
            meeting = resp.meeting
            notice = "已在桌面创建 \(resp.created.count) 条任务"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func saveDecisionsToMemory() async {
        savingMemory = true
        defer { savingMemory = false }
        error = nil
        do {
            let resp = try await link.saveMeetingDecisionsToMemory(id: meeting.id)
            notice = "已将 \(resp.saved) 条决策存入桌面记忆"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func addLocalTodo(from item: DesktopMeetingActionItem) async {
        var noteParts: [String] = []
        if !item.assignee.isEmpty { noteParts.append("负责人：\(item.assignee)") }
        if !item.description.isEmpty { noteParts.append(item.description) }
        noteParts.append("来源会议：\(meeting.displayTitle)")

        var due: Date?
        if !item.deadline.isEmpty {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            due = fmt.date(from: String(item.deadline.prefix(10)))
        }
        let todo = Todo(
            title: item.title,
            notes: noteParts.joined(separator: " · "),
            dueAt: due,
            conversationID: nil,
            source: .manual
        )
        if await model.addTodo(todo) != nil {
            notice = "已加入手机待办：\(item.title)"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func formattedMarkdownSummary() -> String {
        var lines: [String] = ["# \(meeting.displayTitle)"]
        if !meeting.participants.isEmpty {
            lines.append("参会人：\(meeting.participants.joined(separator: "、"))")
        }
        if !meeting.minutes.summary.isEmpty {
            lines.append("\n## 核心摘要\n\(meeting.minutes.summary)")
        }
        if !meeting.minutes.decisions.isEmpty {
            lines.append("\n## 关键决策")
            lines.append(contentsOf: meeting.minutes.decisions.map { "- \($0)" })
        }
        if !meeting.minutes.actionItems.isEmpty {
            lines.append("\n## 行动项")
            for item in meeting.minutes.actionItems {
                let meta = [item.assignee, item.deadline].filter { !$0.isEmpty }.joined(separator: " / ")
                lines.append("- [ ] \(item.title)" + (meta.isEmpty ? "" : "（\(meta)）"))
            }
        }
        if !meeting.minutes.openQuestions.isEmpty {
            lines.append("\n## 待确认问题")
            lines.append(contentsOf: meeting.minutes.openQuestions.map { "- \($0)" })
        }
        return lines.joined(separator: "\n")
    }
}

/// Sheet to create a new desktop meeting directly from iPhone.
struct NewDesktopMeetingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let desktopID: UUID?
    let onCreated: (DesktopMeeting) -> Void

    @State private var title = ""
    @State private var participantsText = ""
    @State private var template: DesktopMeetingTemplate = .general
    @State private var transcript = ""
    @State private var autoAnalyze = true
    @State private var submitting = false
    @State private var error: String?

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("会议主题（如：Q1 产品评审）", text: $title)
                    TextField("参会人（用逗号或顿号分隔，可选）", text: $participantsText)
                    Picker("纪要模板", selection: $template) {
                        ForEach(DesktopMeetingTemplate.allCases) { t in
                            Text(t.displayName).tag(t)
                        }
                    }
                }
                Section {
                    TextField("粘贴会议逐字稿或要点（可选）", text: $transcript, axis: .vertical)
                        .lineLimit(5...12)
                    if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle("创建后自动生成结构化纪要", isOn: $autoAnalyze)
                    }
                } header: {
                    Text("会议记录")
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("新建桌面会议")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(submitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitting ? "创建中…" : "创建") {
                        _Concurrency.Task { await submit() }
                    }
                    .disabled(submitting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() async {
        submitting = true
        defer { submitting = false }
        error = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let participants = participantsText
            .components(separatedBy: CharacterSet(charactersIn: ",，、;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let rawTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let result: DesktopMeeting
            if rawTranscript.isEmpty {
                result = try await link.createMeeting(
                    title: cleanTitle,
                    participants: participants,
                    template: template.rawValue
                )
            } else {
                result = try await link.syncPhoneMeeting(
                    title: cleanTitle,
                    transcript: rawTranscript,
                    participants: participants,
                    template: template,
                    analyze: autoAnalyze
                )
            }
            onCreated(result)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
