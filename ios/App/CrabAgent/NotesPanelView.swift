import AgentCore
import SwiftUI
import UIKit
import WorkStore

/// First-class Notes manager (upgrade design Phase 3.1): search, tag filter,
/// create/edit with Markdown preview, send to chat, convert open questions to
/// todos, delete, and share personal notes.
struct NotesPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedNote: Note?
    @State private var deletingNote: Note?
    @State private var creatingNew = false
    @State private var showingWeekly = false
    @State private var searchText = ""
    @State private var selectedTag: String? = nil
    var initialNoteID: String? = nil
    var onAskAssistant: ((String) -> Void)? = nil

    private var allTags: [String] {
        var counts: [String: Int] = [:]
        for note in model.notes {
            for tag in note.tags where !tag.isEmpty {
                counts[tag, default: 0] += 1
            }
        }
        return counts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }.map(\.key)
    }

    private var filteredNotes: [Note] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.notes.filter { note in
            if let tag = selectedTag, !note.tags.contains(tag) {
                return false
            }
            if !q.isEmpty {
                let matched = note.title.lowercased().contains(q)
                    || note.body.lowercased().contains(q)
                    || note.tags.contains(where: { $0.lowercased().contains(q) })
                    || note.people.contains(where: { $0.lowercased().contains(q) })
                if !matched { return false }
            }
            return true
        }
    }

    var body: some View {
        List {
            if model.notes.isEmpty {
                ContentUnavailableView(
                    "还没有笔记",
                    systemImage: "note.text",
                    description: Text("语音速记、对话后「顺手记一笔」或右上角新建的笔记都会保存在这里。")
                )
            } else {
                if !allTags.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                tagFilterChip(title: "全部 \(model.notes.count)", active: selectedTag == nil) {
                                    selectedTag = nil
                                }
                                ForEach(allTags, id: \.self) { tag in
                                    tagFilterChip(title: "#\(tag)", active: selectedTag == tag) {
                                        selectedTag = (selectedTag == tag) ? nil : tag
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }

                if filteredNotes.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Text("没有匹配的笔记")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("重置筛选") {
                                selectedTag = nil
                                searchText = ""
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    }
                } else {
                    Section {
                        ForEach(filteredNotes) { note in
                            Button { selectedNote = note } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Image(systemName: icon(for: note.source))
                                            .font(.caption).foregroundStyle(.teal)
                                        Text(note.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(note.updatedAt, style: .relative)
                                            .font(.caption2).foregroundStyle(.tertiary)
                                    }
                                    if !note.body.isEmpty {
                                        Text(note.body)
                                            .font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    if !note.tags.isEmpty {
                                        TagRow(tags: note.tags, max: 3, compact: true)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                            .swipeActions(edge: .leading) {
                                if let onAskAssistant {
                                    Button {
                                        onAskAssistant(Self.promptForNote(note))
                                    } label: {
                                        Label("问助手", systemImage: "bubble.left.and.bubble.right")
                                    }
                                    .tint(.teal)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("删除", role: .destructive) {
                                    deletingNote = note
                                }
                            }
                            .contextMenu {
                                if let onAskAssistant {
                                    Button {
                                        onAskAssistant(Self.promptForNote(note))
                                    } label: {
                                        Label("带去问助手", systemImage: "bubble.left.and.bubble.right")
                                    }
                                }
                                Button {
                                    UIPasteboard.general.string = "# \(note.title)\n\n\(note.body)"
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Label("复制全文", systemImage: "doc.on.doc")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    deletingNote = note
                                } label: {
                                    Label("删除笔记", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("笔记")
        .searchable(text: $searchText, prompt: "搜索笔记标题、正文或标签")
        .refreshable { await model.reloadNotes() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showingWeekly = true } label: { Image(systemName: "doc.text.magnifyingglass") }
                    .accessibilityLabel("生成本周周报")
                Button { creatingNew = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新建笔记")
            }
        }
        .task {
            await model.reloadNotes()
            if let initialNoteID, let hit = model.notes.first(where: { $0.id == initialNoteID }) {
                selectedNote = hit
            }
        }
        .sheet(isPresented: $creatingNew) {
            NoteEditorSheet(note: nil, onAskAssistant: onAskAssistant)
        }
        .sheet(item: $selectedNote) { note in
            NoteEditorSheet(note: note, onAskAssistant: onAskAssistant)
        }
        .sheet(isPresented: $showingWeekly) {
            WeeklyReviewSheet()
        }
        .confirmationDialog(
            "删除这条笔记？",
            isPresented: Binding(get: { deletingNote != nil }, set: { if !$0 { deletingNote = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除笔记", role: .destructive) {
                if let note = deletingNote { deleteNote(note) }
                deletingNote = nil
            }
            Button("取消", role: .cancel) { deletingNote = nil }
        } message: {
            Text(deletingNote?.title ?? "")
        }
    }

    private func tagFilterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? Color.teal : Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func deleteNote(_ note: Note) {
        _Concurrency.Task {
            if await model.deleteNote(note.id) {
                SpotlightIndexer.removeNote(id: note.id)
                if let tag = selectedTag, !allTags.contains(tag) {
                    selectedTag = nil
                }
            }
        }
    }

    static func promptForNote(_ note: Note) -> String {
        let excerpt = String(note.body.prefix(800))
        return "请结合我的笔记《\(note.title)》帮我进一步处理：\n\n\(excerpt)"
    }

    private func icon(for source: Note.Source) -> String {
        switch source {
        case .voice: return "waveform"
        case .chat: return "bubble.left"
        case .web: return "globe"
        case .photo: return "camera"
        case .manual: return "note.text"
        }
    }
}

struct NoteEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let note: Note?
    var onAskAssistant: ((String) -> Void)? = nil

    @State private var title: String
    @State private var bodyText: String
    @State private var tagsText: String
    @State private var previewMode: Bool
    @State private var editorTab: EditorTab = .edit
    @State private var copied = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var addedQuestionTodos: Set<String> = []
    @FocusState private var editorFocused: Bool

    private enum EditorTab: String, CaseIterable, Identifiable {
        case edit = "编辑"
        case preview = "预览"
        var id: String { rawValue }
    }

    init(note: Note?, onAskAssistant: ((String) -> Void)? = nil) {
        self.note = note
        self.onAskAssistant = onAskAssistant
        _title = State(initialValue: note?.title ?? "")
        _bodyText = State(initialValue: note?.body ?? "")
        _tagsText = State(initialValue: note?.tags.joined(separator: " ") ?? "")
        _previewMode = State(initialValue: note != nil)
    }

    private var parsedTags: [String] {
        tagsText
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty }
    }

    private var isDirty: Bool {
        if let note {
            return title != note.title || bodyText != note.body || parsedTags != note.tags
        }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !parsedTags.isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if previewMode {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(title.isEmpty ? "未命名笔记" : title).font(.title3.bold())
                                if let people = note?.people, !people.isEmpty {
                                    Label(people.joined(separator: "、"), systemImage: "person.2")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if !parsedTags.isEmpty {
                                    TagRow(tags: parsedTags, max: 6)
                                }
                            }

                            if let note, let onAskAssistant {
                                Button {
                                    dismiss()
                                    onAskAssistant(NotesPanelView.promptForNote(note))
                                } label: {
                                    Label("带去问助手", systemImage: "bubble.left.and.bubble.right")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                            }

                            if copied {
                                Label("已复制笔记内容", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.teal)
                            }

                            MarkdownMessageView(text: bodyText)

                            if let qs = note?.openQuestions, !qs.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("待确认问题").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                    ForEach(qs, id: \.self) { q in
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "questionmark.circle")
                                                .font(.footnote)
                                                .foregroundStyle(.orange)
                                                .padding(.top, 2)
                                            Text(q)
                                                .font(.footnote)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if addedQuestionTodos.contains(q) {
                                                Label("已加待办", systemImage: "checkmark")
                                                    .font(.caption2.weight(.medium))
                                                    .foregroundStyle(.teal)
                                            } else {
                                                Button("+ 待办") {
                                                    addQuestionAsTodo(q)
                                                }
                                                .font(.caption2.weight(.semibold))
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                                .tint(.teal)
                                            }
                                        }
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding()
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("模式", selection: $editorTab) {
                            ForEach(EditorTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        .padding(.vertical, 8)

                        if editorTab == .preview {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(title.isEmpty ? "未命名笔记" : title).font(.title3.bold())
                                    if !parsedTags.isEmpty { TagRow(tags: parsedTags, max: 6) }
                                    Divider()
                                    if bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text("还没有正文内容。")
                                            .font(.footnote)
                                            .foregroundStyle(.tertiary)
                                    } else {
                                        MarkdownMessageView(text: bodyText)
                                    }
                                }
                                .padding()
                            }
                        } else {
                            Form {
                                Section("标题") { TextField("笔记标题", text: $title).focused($editorFocused) }
                                Section("正文（支持 Markdown）") {
                                    TextEditor(text: $bodyText)
                                        .frame(minHeight: 220)
                                        .focused($editorFocused)
                                }
                                Section("标签（空格分隔）") { TextField("例如：客户 Q1", text: $tagsText).focused($editorFocused) }
                                if let saveError {
                                    Section {
                                        Label(saveError, systemImage: "exclamationmark.triangle")
                                            .font(.footnote)
                                            .foregroundStyle(.red)
                                    }
                                }
                            }
                            .scrollDismissesKeyboard(.interactively)
                        }
                    }
                }
            }
            .navigationTitle(note == nil ? "新建笔记" : (previewMode ? "笔记详情" : "编辑笔记"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving || (!previewMode && isDirty))
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editorFocused = false }
                }
                ToolbarItem(placement: .cancellationAction) {
                    if !previewMode, let note {
                        Button("取消") {
                            if isDirty {
                                confirmingDiscard = true
                            } else {
                                title = note.title
                                bodyText = note.body
                                tagsText = note.tags.joined(separator: " ")
                                previewMode = true
                            }
                        }
                        .disabled(saving)
                    } else {
                        Button("关闭") {
                            if !previewMode && isDirty {
                                confirmingDiscard = true
                            } else {
                                dismiss()
                            }
                        }
                        .disabled(saving)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if note != nil, previewMode {
                        Menu {
                            Button {
                                UIPasteboard.general.string = "# \(title)\n\n\(bodyText)"
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                copied = true
                                _Concurrency.Task {
                                    try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                                    copied = false
                                }
                            } label: {
                                Label("复制全文", systemImage: "doc.on.doc")
                            }
                            ShareLink(item: "# \(title)\n\n\(bodyText)") {
                                Label("分享 / 导出", systemImage: "square.and.arrow.up")
                            }
                            Divider()
                            Button(role: .destructive) {
                                confirmingDelete = true
                            } label: {
                                Label("删除笔记", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多笔记操作")

                        Button("编辑") {
                            editorTab = .edit
                            previewMode = false
                        }
                    } else {
                        Button(saving ? "保存中…" : "保存") { _Concurrency.Task { await save() } }
                            .disabled(saving || (title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    }
                }
            }
            .confirmationDialog("放弃未保存的更改？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) {
                    if let note {
                        title = note.title
                        bodyText = note.body
                        tagsText = note.tags.joined(separator: " ")
                        previewMode = true
                    } else {
                        dismiss()
                    }
                }
                Button("继续编辑", role: .cancel) {}
            }
            .confirmationDialog("删除这条笔记？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除笔记", role: .destructive) {
                    if let note {
                        _Concurrency.Task {
                            if await model.deleteNote(note.id) {
                                SpotlightIndexer.removeNote(id: note.id)
                            }
                            dismiss()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func addQuestionAsTodo(_ question: String) {
        _Concurrency.Task {
            let todo = Todo(title: question, conversationID: note?.conversationID, source: .manual)
            if await model.addTodo(todo) != nil {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                addedQuestionTodos.insert(question)
            }
        }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        let tags = parsedTags
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = note {
            if let updated = await model.updateNote(id: existing.id, title: trimmedTitle.isEmpty ? existing.title : trimmedTitle, body: bodyText, tags: tags) {
                SpotlightIndexer.index(note: updated)
                dismiss()
            } else {
                saveError = "保存失败，请重试。"
            }
        } else {
            let finalTitle = trimmedTitle.isEmpty ? String(trimmedBody.prefix(24)) : trimmedTitle
            let created = Note(
                title: finalTitle,
                body: bodyText, tags: tags, source: .manual
            )
            if let saved = await model.addNote(created) {
                SpotlightIndexer.index(note: saved)
                dismiss()
            } else {
                saveError = "创建笔记失败，请重试。"
            }
        }
    }
}

/// Interactive Weekly Review sheet (upgrade design Phase 3.2).
struct WeeklyReviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var markdown = ""
    @State private var filename = ""
    @State private var loading = true
    @State private var error: String?
    @State private var savedNotice: String?
    @State private var saveError: String?
    @State private var artifactSaved = false
    @State private var savingArtifact = false

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在汇总本周待办、笔记与对话…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    ContentUnavailableView {
                        Label("暂时无法生成周报", systemImage: "doc.text")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { _Concurrency.Task { await generate() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let savedNotice {
                                Label(savedNotice, systemImage: "checkmark.circle.fill")
                                    .font(.footnote).foregroundStyle(.teal)
                            }
                            if let saveError {
                                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                            MarkdownMessageView(text: markdown)
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("本周周报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if !markdown.isEmpty {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ShareLink(item: markdown) { Image(systemName: "square.and.arrow.up") }
                        Button(artifactSaved ? "已保存" : "存为成果") {
                            guard !savingArtifact && !artifactSaved else { return }
                            savingArtifact = true
                            saveError = nil
                            _Concurrency.Task {
                                defer { savingArtifact = false }
                                if await model.saveWeeklyReviewArtifact(filename: filename, markdown: markdown) != nil {
                                    artifactSaved = true
                                    savedNotice = "已保存为成果 \(filename).md，可在「我的 → 对话成果」查看。"
                                } else {
                                    saveError = "保存失败，请先新建一个对话后重试。"
                                }
                            }
                        }
                        .disabled(savingArtifact || artifactSaved)
                    }
                }
            }
            .task { await generate() }
        }
    }

    private func generate() async {
        loading = true
        error = nil
        switch await model.generateWeeklyReview() {
        case .generated(let md, let name):
            markdown = md
            filename = name
        case .insufficientData:
            error = "本周还没有足够的待办、笔记或对话记录，先记录几件事再来生成吧。"
        case .noProvider:
            error = "请先在「设置 → 模型设置」里连接一个模型。"
        case .failed(let reason):
            error = "生成失败：\(reason)"
        }
        loading = false
    }
}
