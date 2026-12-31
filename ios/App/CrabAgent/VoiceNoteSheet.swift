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
    @State private var mode: VoiceNoteStructure.Mode = .quickNote
    @State private var phase: Phase = .recording
    @State private var rawTranscript = ""
    @State private var recordedDurationSeconds = 0
    @State private var structureTask: _Concurrency.Task<Void, Never>?
    @State private var error: String?
    @State private var saving = false
    @State private var syncingToDesktopOnly = false
    @State private var syncToDesktopMeeting = false
    @State private var desktopMeetingTemplate: DesktopMeetingTemplate = .general
    @State private var desktopMeetingAutoAnalyze = true
    @State private var desktopMeetingTitle = ""
    @State private var confirmingDiscard = false
    /// Working copies the user edits in the review card.
    @State private var draftTodos: [VoiceNoteStructure.Todo] = []
    @State private var draftQuestions: [String] = []
    @State private var draftNotes = ""
    @State private var people: [String] = []

    private var activeDesktopLink: DesktopLink? {
        let candidate = model.desktops.activeLink ?? model.desktop
        return candidate.config != nil ? candidate : nil
    }

    private var hasSavableContent: Bool {
        let hasValidTodo = draftTodos.contains { $0.keep && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let hasNoteContent = !draftNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !people.isEmpty || !draftQuestions.isEmpty
        return hasValidTodo || hasNoteContent || (syncToDesktopMeeting && !rawTranscript.isEmpty)
    }

    private var isPermissionError: Bool {
        guard let error else { return false }
        return error.contains("权限")
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .recording: recordingView
                case .structuring: structuringView
                case .review: reviewView
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if phase == .review && hasSavableContent {
                            confirmingDiscard = true
                        } else {
                            cancelAndDismiss()
                        }
                    }
                    .disabled(saving)
                }
                if phase == .review {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saving ? "保存中…" : "保存") { _Concurrency.Task { await save() } }
                            .disabled(saving || !hasSavableContent)
                            .accessibilityIdentifier("voice-save")
                    }
                }
            }
            .interactiveDismissDisabled(recorder.isRecording || phase == .structuring || saving || (phase == .review && hasSavableContent))
            .confirmationDialog("放弃这次速记内容？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃并关闭", role: .destructive) { cancelAndDismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("语音速记", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                if isPermissionError {
                    Button("打开系统设置") { openAppSettings() }
                }
                Button("好", role: .cancel) {}
            } message: { Text(error ?? "") }
            .onChange(of: recorder.error) { _, err in
                if let err, !err.isEmpty { error = err }
            }
        }
        .onDisappear {
            structureTask?.cancel()
            if recorder.isRecording { recorder.cancel() }
        }
    }

    private func cancelAndDismiss() {
        structureTask?.cancel()
        if recorder.isRecording { recorder.cancel() }
        dismiss()
    }

    // MARK: - Recording

    private var recordingView: some View {
        VStack(spacing: 20) {
            Picker("记录模式", selection: $mode) {
                ForEach(VoiceNoteStructure.Mode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .disabled(recorder.isRecording)

            Spacer()
            VStack(spacing: 10) {
                Image(systemName: recorder.isRecording ? "waveform" : "mic.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(recorder.isRecording ? .red : .teal)
                    .scaleEffect(recorder.isRecording ? 1 + CGFloat(recorder.audioLevel) * 0.8 : 1)
                    .animation(.easeOut(duration: 0.12), value: recorder.audioLevel)
                if recorder.phase == .listening {
                    Text(formattedElapsed)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                }
                Text(statusLine).font(.subheadline).foregroundStyle(.secondary)
                if recorder.isRecording {
                    Label("支持锁屏或切换 App 继续录音（灵动岛显示进度）", systemImage: "lock.open.display")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                }
                if recorder.onServer {
                    Label("当前语言没有离线模型，这段会经过苹果服务器识别。", systemImage: "network")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(recorder.transcript.isEmpty ? "点下面的按钮开始说话" : recorder.transcript)
                        .font(recorder.transcript.isEmpty ? .body : .body.leading(.tight))
                        .foregroundStyle(recorder.transcript.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .id("transcript-tail")
                }
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .frame(minHeight: 140, maxHeight: 240)
                .onChange(of: recorder.transcript) { _, _ in
                    proxy.scrollTo("transcript-tail", anchor: .bottom)
                }
            }

            Spacer()

            VStack(spacing: 10) {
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
                .disabled(recorder.phase == .requestingPermission || recorder.phase == .preparingModel || recorder.phase == .finishing)
                .accessibilityIdentifier("voice-toggle")

                if recorder.isRecording {
                    Button("放弃本次录音，重新说") {
                        recorder.cancel()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }

            Text("点一下开始，再点一下结束。助手会把待办、人名、截止时间整理出来，你确认后才保存。")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(20)
    }

    private var structuringView: some View {
        VStack(spacing: 16) {
            ProgressView("正在整理待办与要点…")
            Button("直接按原文保存为笔记") {
                structureTask?.cancel()
                draftNotes = rawTranscript
                draftTodos = []
                draftQuestions = []
                people = []
                phase = .review
            }
            .font(.footnote)
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var formattedElapsed: String {
        let mins = recorder.elapsedSeconds / 60
        let secs = recorder.elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private var statusLine: String {
        switch recorder.phase {
        case .idle: return mode == .meeting ? "点一下开始录制会议" : "点一下开始"
        case .requestingPermission: return "正在请求权限…"
        case .preparingModel: return "正在准备离线识别模型（首次需要下载）…"
        case .listening: return mode == .meeting ? "正在持续录音并离线转写…" : "正在听…"
        case .finishing: return "正在收尾…"
        }
    }

    private func toggleRecording() async {
        if recorder.isRecording {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let elapsed = recorder.elapsedSeconds
            let text = await recorder.stop()
            guard !text.isEmpty else { error = "没有听到内容。"; return }
            rawTranscript = text
            recordedDurationSeconds = elapsed
            let defaultTitlePrefix = mode == .meeting ? "会议纪要 " : "语音速记 "
            desktopMeetingTitle = defaultTitlePrefix + Date.now.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "zh_CN")))
            syncToDesktopMeeting = (mode == .meeting && activeDesktopLink != nil)
            phase = .structuring
            structureTask?.cancel()
            let selectedMode = mode
            structureTask = _Concurrency.Task {
                let result = await model.structureVoiceNote(text, mode: selectedMode)
                guard !_Concurrency.Task.isCancelled else { return }
                switch result {
                case .structured(let out):
                    draftTodos = out.todos
                    draftQuestions = out.questions
                    draftNotes = out.notes
                    people = out.people
                    phase = .review
                case .noProvider:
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
            }
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            await recorder.start(modeTitle: mode.title, enableLiveActivity: true)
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
            if activeDesktopLink != nil {
                Section {
                    Toggle("同步到桌面会议助手", isOn: $syncToDesktopMeeting)
                    if syncToDesktopMeeting {
                        TextField("会议主题", text: $desktopMeetingTitle)
                        Picker("桌面纪要模板", selection: $desktopMeetingTemplate) {
                            ForEach(DesktopMeetingTemplate.allCases) { tpl in
                                Text(tpl.displayName).tag(tpl)
                            }
                        }
                        Toggle("由桌面 AI 自动生成完整纪要", isOn: $desktopMeetingAutoAnalyze)
                    }
                } header: {
                    Text("桌面协同")
                } footer: {
                    Text("保存时会把完整转写内容同步至已连接的 Mac 会议助手（即使手机未配置云端模型，也可在桌面生成结构化纪要）。")
                }
            }
            Section {
                Button("放弃整理，重新录音") {
                    draftTodos = []
                    draftQuestions = []
                    draftNotes = ""
                    people = []
                    phase = .recording
                }
                .foregroundStyle(.secondary)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var hadFailure = false
        for todo in draftTodos where todo.keep && !todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ok = await model.addTodo(Todo(
                title: todo.title.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: todo.person.map { "相关人：\($0)" } ?? "",
                dueAt: todo.due, conversationID: nil, source: .voice
            ))
            if ok == nil { hadFailure = true }
        }
        let trimmedNotes = draftNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty || !people.isEmpty || !draftQuestions.isEmpty {
            let prefix = mode == .meeting ? "会议纪要 " : "语音速记 "
            let title = prefix + Date.now.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "zh_CN")))
            let note = Note(
                title: title,
                body: trimmedNotes,
                people: people,
                openQuestions: draftQuestions,
                source: .voice,
                conversationID: nil
            )
            if let savedNote = await model.addNote(note) {
                SpotlightIndexer.index(note: savedNote)
            } else {
                hadFailure = true
            }
        }
        var desktopSyncError: String?
        if syncToDesktopMeeting, let desktopLink = activeDesktopLink {
            let syncText = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? trimmedNotes
                : rawTranscript
            let cleanMeetingTitle = desktopMeetingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = cleanMeetingTitle.isEmpty
                ? "手机会议 " + Date.now.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "zh_CN")))
                : cleanMeetingTitle
            do {
                _ = try await desktopLink.syncPhoneMeeting(
                    title: finalTitle,
                    transcript: syncText,
                    participants: people,
                    template: desktopMeetingTemplate,
                    durationSeconds: recordedDurationSeconds,
                    analyze: desktopMeetingAutoAnalyze
                )
            } catch {
                desktopSyncError = error.localizedDescription
            }
        }
        if hadFailure {
            error = "部分本地内容保存失败，请重试。"
        } else if let desktopSyncError {
            error = "本机已保存，但同步到桌面会议助手失败：\(desktopSyncError)"
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        }
    }
}

/// One editable todo row: a keep-toggle (so the user can drop an item the
/// model invented without losing it from view), title, optional due.
private struct TodoDraftRow: View {
    @Binding var todo: VoiceNoteStructure.Todo
    @State private var editingDue = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { todo.keep.toggle() } label: {
                Image(systemName: todo.keep ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(todo.keep ? .teal : .secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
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
                        if !editingDue && todo.due == nil {
                            todo.due = Date().addingTimeInterval(3600)
                        }
                        editingDue.toggle()
                    } label: {
                        Label(todo.due.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "zh_CN"))) } ?? "加时间",
                              systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(todo.due == nil ? Color.secondary : Color.teal)
                            .padding(.vertical, 4)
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
