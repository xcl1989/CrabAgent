import AgentCore
import ContextLayer
import SwiftUI

/// "My" tab: what the assistant knows about me, in the user's words.
///
/// Top: a readable profile built from confirmed entries. Each row can be
/// edited, deleted, or have model-sending switched off. "+" adds a fact the
/// user types — it lands as confirmed, never in the pending inbox.
/// Below: the pending inbox (mined from conversations) and artifacts.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @State private var summary: AppModel.ProfileSummary?
    @State private var pendingCount = 0
    @State private var adding = false
    @State private var editing: Memory?
    @State private var message: String?
    /// Bumped by the owner (Today's "告诉助手一件事") to open the add sheet.
    var addRequest = 0
    let onSearch: () -> Void
    var onUseSkill: ((Skill) -> Void)? = nil
    var onAskWithDraft: ((String) -> Void)? = nil
    var onOpenConversation: ((String) -> Void)? = nil

    private let layerTitles: [MemoryLayer: String] = [.profile: "关于我", .preference: "我的偏好", .state: "正在进行"]

    var body: some View {
        List {
            Section {
                if let summary {
                    if summary.profile.isEmpty && summary.preferences.isEmpty && summary.ongoing.isEmpty {
                        Text("告诉助手你是谁、喜欢什么、最近在忙什么，它会用这些来理解你。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach([MemoryLayer.profile, .preference, .state], id: \.self) { layer in
                        let items = entries(for: layer, in: summary)
                        if !items.isEmpty {
                            Text(layerTitles[layer] ?? "").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(items) { memory in row(memory) }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("助手眼中的我")
                    Spacer()
                    Button { adding = true } label: { Image(systemName: "plus.circle.fill") }
                        .accessibilityLabel("告诉助手一件事")
                }
            } footer: {
                Text("这里只显示你确认过的内容。「不发模型」的条目只保存在本机，不会发给 AI。")
            }

            Section {
                Button(action: onSearch) {
                    HStack {
                        Label("搜索对话、文件和记忆", systemImage: "magnifyingglass")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("profile-search")
                NavigationLink(destination: NotesPanelView(onAskAssistant: onAskWithDraft)) {
                    HStack {
                        Label("我的笔记", systemImage: "note.text")
                        Spacer()
                        if !model.notes.isEmpty {
                            Text("\(model.notes.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink(destination: SkillsPanelView(onUseSkill: onUseSkill)) {
                    HStack {
                        Label("我的技能", systemImage: "wand.and.stars")
                        Spacer()
                        if !model.skills.isEmpty {
                            let enabled = model.enabledSkills.count
                            let total = model.skills.count
                            Text(enabled == total ? "\(total)" : "\(enabled)/\(total)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink(destination: MemoryPanelView(onOpenConversation: onOpenConversation)) {
                    HStack {
                        Label("助手记住的事", systemImage: "checkmark.bubble")
                        Spacer()
                        if pendingCount > 0 {
                            Text("\(pendingCount) 条待确认").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                NavigationLink(destination: ArtifactPanelView()) {
                    Label("当前对话的成果", systemImage: "doc.richtext")
                }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("我的")
        .task(id: model.memoryRevision) { await reload() }
        .onChange(of: addRequest) { _, _ in if addRequest > 0 { adding = true } }
        .sheet(isPresented: $adding) {
            ProfileEditorSheet(existingSummary: summary) { result in
                adding = false
                switch result {
                case .success: message = "已记住。"
                case .failure(let rejection): message = rejection.message
                }
            }
        }
        .sheet(item: $editing) { memory in
            MemoryEditSheet(memory: memory) { text in
                editing = nil
                Task {
                    if !(await model.editMemory(memory.id, content: text)) { message = "没有保存这次修改。" }
                }
            }
        }
    }

    private func entries(for layer: MemoryLayer, in summary: AppModel.ProfileSummary) -> [Memory] {
        switch layer {
        case .profile: summary.profile
        case .preference: summary.preferences
        case .state: summary.ongoing
        case .episode: []
        }
    }

    private func row(_ memory: Memory) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(memory.content).font(.body)
                HStack(spacing: 6) {
                    if memory.pinned { Text("常驻").font(.caption2).padding(.horizontal, 5).background(.teal.opacity(0.15), in: Capsule()) }
                    if memory.syncScope == .sharedWithDesktop { Text("同步 Mac").font(.caption2).padding(.horizontal, 5).background(.blue.opacity(0.14), in: Capsule()).foregroundStyle(.blue) }
                    if !memory.allowsModelSend { Text("不发模型").font(.caption2).foregroundStyle(.orange) }
                    Text(memory.source == .userEdit ? "你添加的" : "来自对话").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button { editing = memory } label: { Image(systemName: "pencil.circle").font(.title3) }
                .buttonStyle(.borderless).accessibilityLabel("编辑")
            Menu {
                Button(memory.allowsModelSend ? "不再发给模型" : "允许发给模型") {
                    _Concurrency.Task { _ = await model.setMemorySendable(memory.id, !memory.allowsModelSend) }
                }
                if memory.allowsModelSend && memory.sensitivity != .private {
                    Button(memory.syncScope == .sharedWithDesktop ? "改为仅保留本机" : "允许同步到 Mac") {
                        _Concurrency.Task {
                            let next: MemorySyncScope = memory.syncScope == .sharedWithDesktop ? .deviceOnly : .sharedWithDesktop
                            if !(await model.setMemorySyncScope(memory.id, next)) {
                                message = "含敏感信息的记忆不允许同步到桌面。"
                            }
                        }
                    }
                }
                Button("删除", role: .destructive) {
                    Task { _ = await model.resolveMemory(memory.id, keep: false) }
                }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .buttonStyle(.borderless).accessibilityLabel("更多")
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            Button("删除", role: .destructive) { Task { _ = await model.resolveMemory(memory.id, keep: false) } }
        }
    }

    private func reload() async {
        summary = await model.profileSummary()
        pendingCount = await model.memories.all().filter { $0.confidence == .pending && !$0.archived }.count
    }
}

/// One field + a layer picker. Validation errors stay in the sheet.
struct ProfileEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existingSummary: AppModel.ProfileSummary?
    let onDone: (Result<Memory, ProfileEditor.Rejection>) -> Void
    @State private var layer: MemoryLayer = .profile
    @State private var text = ""
    @State private var rejection: ProfileEditor.Rejection?
    @State private var saving = false

    private var draft: ProfileEditor.Draft { .init(layer: layer, content: text) }
    private var isValid: Bool { ProfileEditor.validate(draft) == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $layer) {
                        Text("关于我").tag(MemoryLayer.profile)
                        Text("我的偏好").tag(MemoryLayer.preference)
                        Text("正在进行").tag(MemoryLayer.state)
                    }
                    .pickerStyle(.segmented)
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("profile-entry-text")
                } footer: {
                    Text(footer)
                }
                if let rejection {
                    Section { Text(rejection.message).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("告诉助手一件事").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "正在保存…" : "记住") { save() }
                        .disabled(!isValid || saving)
                        .accessibilityIdentifier("profile-entry-save")
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private var placeholder: String {
        switch layer {
        case .profile: "例如：我是做前端开发的，团队 6 个人"
        case .preference: "例如：回复尽量简短，先给结论"
        case .state: "例如：这周五下午要接孩子"
        case .episode: ""
        }
    }

    private var footer: String {
        switch layer {
        case .profile: "稳定的事实。第一条会常驻在助手的上下文里。"
        case .preference: "你希望助手怎么对待你。"
        case .state: "正在进行的事，30 天后自动归档。"
        case .episode: ""
        }
    }

    private func save() {
        guard isValid, !saving else { return }
        saving = true
        rejection = nil
        Task {
            let result = await model.addProfileEntry(draft)
            saving = false
            switch result {
            case .success: onDone(.success(Memory(layer: .profile, key: "", content: "", source: .userEdit, sourceRef: "")))
            case .failure(let r): rejection = r
            }
        }
    }
}

struct MemoryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let memory: Memory
    let onSave: (String) -> Void
    @State private var text: String

    init(memory: Memory, onSave: @escaping (String) -> Void) {
        self.memory = memory
        self.onSave = onSave
        _text = State(initialValue: memory.content)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("内容", text: $text, axis: .vertical).lineLimit(1...4)
                if memory.allowsModelSend == false {
                    Text("这条目前不会发给模型。").font(.caption).foregroundStyle(.orange)
                }
            }
            .navigationTitle("编辑").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { onSave(text); dismiss() }
                        .disabled(ProfileEditor.validate(.init(layer: memory.layer, content: text)) != nil)
                }
            }
        }
    }
}
