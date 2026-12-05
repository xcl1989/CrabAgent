import AgentCore
import SwiftUI
import WorkStore

/// Voice note → structure (tools roadmap §2.2).
///
/// Three phases in one sheet: hold to talk (live transcript grows), the
/// model structures it, then a card where the user edits or drops each
/// item before anything is written. Nothing lands in the store from a
/// transcript alone — the point is that the user confirms what the
/// assistant heard.
struct VoiceNoteSheet: View {
    enum Phase: Equatable {
        case recording
        case structuring
        case review
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = VoiceRecorder()
    @State private var phase: Phase = .recording
    @State private var output: VoiceNoteStructure.Output?
    @State private var error: String?
    @State private var saveNotice: String?
    /// Working copies the user edits in the review card.
    @State private var draftTodos: [VoiceNoteStructure.Todo] = []
    @State private var draftQuestions: [String] = []
    @State private var draftNotes = ""
    @State private var people: [String] = []

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .recording: recordingView
                case .structuring: ProgressView("正在整理…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .review: reviewView
                }
            }
            .navigationTitle("语音速记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if recorder.isRecording { recorder.cancel() }
                        dismiss()
                    }
                }
                if phase == .review {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { _Concurrency.Task { await save() } }
                            .disabled(!draftTodos.contains { $0.keep } && draftNotes.isEmpty)
                            .accessibilityIdentifier("voice-save")
                    }
                }
            }
            .interactiveDismissDisabled(recorder.isRecording || phase == .structuring)
            .alert("语音速记", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .onDisappear { if recorder.isRecording { recorder.cancel() } }
    }

    // MARK: - Recording

    private var recordingView: some View {
        VStack(spacing: 24) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: recorder.isRecording ? "waveform" : "mic.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(recorder.isRecording ? .red : .teal)
                    .scaleEffect(recorder.isRecording ? 1 + CGFloat(recorder.audioLevel) * 0.8 : 1)
                    .animation(.easeOut(duration: 0.12), value: recorder.audioLevel)
                Text(statusLine).font(.subheadline).foregroundStyle(.secondary)
                if recorder.onServer {
                    Label("当前语言没有离线模型，这段会经过苹果服务器识别。", systemImage: "network")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            ScrollView {
                Text(recorder.transcript.isEmpty ? "点下面的按钮开始说话" : recorder.transcript)
                    .font(recorder.transcript.isEmpty ? .body : .body.leading(.tight))
                    .foregroundStyle(recorder.transcript.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
            .frame(minHeight: 140, maxHeight: 240)

            Spacer()

            Button {
                _Concurrency.Task { await toggleRecording() }
            } label: {
                Label(recorder.isRecording ? "说完，点这里结束" : "点一下开始说话",
                      systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.borderedProminent)
            .tint(recorder.isRecording ? .red : .teal)
            .disabled(recorder.phase == .requestingPermission || recorder.phase == .preparingModel)
            .accessibilityIdentifier("voice-toggle")

            Text("点一下开始，再点一下结束。助手会把待办、人名、截止时间整理出来，你确认后才保存。")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(20)
    }

    private var statusLine: String {
        switch recorder.phase {
        case .idle: return "点一下开始"
        case .requestingPermission: return "正在请求权限…"
        case .preparingModel: return "正在准备离线识别模型（首次需要下载）…"
        case .listening: return "正在听…"
        case .finishing: return "正在收尾…"
        }
    }

    private func toggleRecording() async {
        if recorder.isRecording {
            let text = await recorder.stop()
            guard !text.isEmpty else { error = "没有听到内容。"; return }
            phase = .structuring
            switch await model.structureVoiceNote(text) {
            case .structured(let out):
                draftTodos = out.todos
                draftQuestions = out.questions
                draftNotes = out.notes
                people = out.people
                phase = .review
            case .noProvider:
                // Keep the transcript as a plain note the user can still use.
                draftNotes = text
                error = "没有配置模型，这段话只保留为笔记，不会提取待办。"
                phase = .review
            case .empty:
                error = "没有听到内容。"
                phase = .recording
            case .failed(let reason):
                draftNotes = text
                error = "整理失败（\(reason)），这段话只保留为笔记。"
                phase = .review
            }
        } else {
            await recorder.start()
            if let failure = recorder.error { error = failure }
        }
    }

    // MARK: - Review

    private var reviewView: some View {
        Form {
            if !draftTodos.isEmpty {
                Section {
                    ForEach($draftTodos) { $todo in
                        TodoDraftRow(todo: $todo)
                    }
                    .onDelete { draftTodos.remove(atOffsets: $0) }
                } header: { Text("待办 · \(draftTodos.count)") } footer: {
                    Text("勾选的会保存到「今天 → 继续处理」。")
                }
            }
            if !people.isEmpty {
                Section("提到的人") {
                    Text(people.joined(separator: "、"))
                }
            }
            if !draftQuestions.isEmpty {
                Section {
                    ForEach(draftQuestions, id: \.self) { q in
                        Label(q, systemImage: "questionmark.circle").font(.body)
                    }
                } header: { Text("待确认 · \(draftQuestions.count)") } footer: {
                    Text("这些问题文本里没有答案，留着提醒你回头问。")
                }
            }
            Section {
                TextField("这段话讲了什么", text: $draftNotes, axis: .vertical)
                    .lineLimit(2...6)
            } header: { Text("笔记") }
        }
    }

    private func save() async {
        var saved = 0
        for todo in draftTodos where todo.keep && !todo.title.trimmingCharacters(in: .whitespaces).isEmpty {
            if await model.addTodo(Todo(
                title: todo.title, notes: todo.person.map { "相关人：\($0)" } ?? "",
                dueAt: todo.due, conversationID: model.activeConversationID, source: .voice
            )) != nil { saved += 1 }
        }
        if !draftNotes.isEmpty {
            let title = "语音速记 " + Date.now.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "zh_CN")))
            let note = Note(
                title: title,
                body: draftNotes,
                people: people,
                openQuestions: draftQuestions,
                source: .voice,
                conversationID: model.activeConversationID
            )
            if let savedNote = await model.addNote(note) {
                SpotlightIndexer.index(note: savedNote)
            }
        }
        saveNotice = saved > 0 ? "已保存 \(saved) 条待办" : "已保存笔记"
        dismiss()
    }
}

/// One editable todo row: a keep-toggle (so the user can drop an item the
/// model invented without losing it from view), title, optional due.
private struct TodoDraftRow: View {
    @Binding var todo: VoiceNoteStructure.Todo
    @State private var editingDue = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { todo.keep.toggle() } label: {
                Image(systemName: todo.keep ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(todo.keep ? .teal : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.keep ? "保留 \(todo.title)" : "不保存 \(todo.title)")
            VStack(alignment: .leading, spacing: 6) {
                TextField("待办", text: $todo.title).font(.body).opacity(todo.keep ? 1 : 0.5)
                HStack(spacing: 10) {
                    if let person = todo.person, !person.isEmpty {
                        Label(person, systemImage: "person").font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        editingDue.toggle()
                    } label: {
                        Label(todo.due.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "zh_CN"))) } ?? "加时间",
                              systemImage: "clock")
                            .font(.caption).foregroundStyle(todo.due == nil ? Color.secondary : Color.teal)
                    }
                    .buttonStyle(.plain)
                }
                if editingDue {
                    DatePicker("截止", selection: Binding(
                        get: { todo.due ?? .now.addingTimeInterval(3600) },
                        set: { todo.due = $0 }
                    ), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    Button("清除时间") { todo.due = nil; editingDue = false }.font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
