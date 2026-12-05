import AgentCore
import SwiftUI
import WorkStore

/// First-class Notes manager (upgrade design Phase 3.1): view, create, edit,
/// delete, and share personal notes captured from voice, chat, or manually.
struct NotesPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedNote: Note?
    @State private var creatingNew = false
    @State private var showingWeekly = false
    var initialNoteID: String? = nil

    var body: some View {
        List {
            if model.notes.isEmpty {
                ContentUnavailableView(
                    "还没有笔记",
                    systemImage: "note.text",
                    description: Text("语音速记、对话后「顺手记一笔」或右上角新建的笔记都会保存在这里。")
                )
            } else {
                ForEach(model.notes) { note in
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
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            _Concurrency.Task {
                                if await model.deleteNote(note.id) {
                                    SpotlightIndexer.removeNote(id: note.id)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("笔记")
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
            NoteEditorSheet(note: nil)
        }
        .sheet(item: $selectedNote) { note in
            NoteEditorSheet(note: note)
        }
        .sheet(isPresented: $showingWeekly) {
            WeeklyReviewSheet()
        }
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

    @State private var title: String
    @State private var bodyText: String
    @State private var tagsText: String
    @State private var previewMode: Bool

    init(note: Note?) {
        self.note = note
        _title = State(initialValue: note?.title ?? "")
        _bodyText = State(initialValue: note?.body ?? "")
        _tagsText = State(initialValue: note?.tags.joined(separator: " ") ?? "")
        _previewMode = State(initialValue: note != nil)
    }

    var body: some View {
        NavigationStack {
            Group {
                if previewMode {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(title.isEmpty ? "未命名笔记" : title).font(.title3.bold())
                            if let people = note?.people, !people.isEmpty {
                                Label(people.joined(separator: "、"), systemImage: "person.2")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            MarkdownMessageView(text: bodyText)
                            if let qs = note?.openQuestions, !qs.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("待确认问题").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                    ForEach(qs, id: \.self) { q in
                                        Label(q, systemImage: "questionmark.circle").font(.footnote)
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .padding()
                    }
                } else {
                    Form {
                        Section("标题") { TextField("笔记标题", text: $title) }
                        Section("正文（支持 Markdown）") {
                            TextEditor(text: $bodyText).frame(minHeight: 220)
                        }
                        Section("标签（空格分隔）") { TextField("例如：客户 Q1", text: $tagsText) }
                    }
                }
            }
            .navigationTitle(note == nil ? "新建笔记" : (previewMode ? "笔记详情" : "编辑笔记"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if note != nil {
                        ShareLink(item: "# \(title)\n\n\(bodyText)") {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Button(previewMode ? "编辑" : "保存") {
                            if previewMode { previewMode = false } else { _Concurrency.Task { await save() } }
                        }
                    } else {
                        Button("保存") { _Concurrency.Task { await save() } }
                            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func save() async {
        let tags = tagsText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if let existing = note {
            if let updated = await model.updateNote(id: existing.id, title: title, body: bodyText, tags: tags) {
                SpotlightIndexer.index(note: updated)
            }
        } else {
            let created = Note(
                title: title.isEmpty ? String(bodyText.prefix(24)) : title,
                body: bodyText, tags: tags, source: .manual
            )
            if let saved = await model.addNote(created) {
                SpotlightIndexer.index(note: saved)
            }
        }
        dismiss()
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

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在汇总本周待办、笔记与对话…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    ContentUnavailableView("暂时无法生成周报", systemImage: "doc.text", description: Text(error))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let savedNotice {
                                Label(savedNotice, systemImage: "checkmark.circle.fill")
                                    .font(.footnote).foregroundStyle(.teal)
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
                        Button("存为成果") {
                            _Concurrency.Task {
                                if await model.saveWeeklyReviewArtifact(filename: filename, markdown: markdown) != nil {
                                    savedNotice = "已保存为成果 \(filename).md"
                                }
                            }
                        }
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
