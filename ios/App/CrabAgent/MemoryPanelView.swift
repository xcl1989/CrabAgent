import AgentCore
import ContextLayer
import SwiftUI
import UIKit

/// Memory panel (design §6.1): pending inbox on top (with batch actions and
/// jump-to-source conversation), searchable across all layers, inline add,
/// edit, and model-send privacy toggle.
struct MemoryPanelView: View {
    @Environment(AppModel.self) private var model
    var initialSearch: String = ""
    var includeSensitiveOnOpen: Bool = false
    var onOpenConversation: ((String) -> Void)? = nil

    @State private var sections: [AppModel.MemorySection] = []
    @State private var loaded = false
    @State private var showSensitive: Bool
    @State private var runningExtraction = false
    @State private var batchWorking = false
    @State private var message: String?
    @State private var searchText: String
    @State private var adding = false
    @State private var editing: Memory?
    @State private var deleting: Memory?
    @State private var confirmingClearPending = false

    init(
        initialSearch: String = "",
        includeSensitiveOnOpen: Bool = false,
        onOpenConversation: ((String) -> Void)? = nil
    ) {
        self.initialSearch = initialSearch
        self.includeSensitiveOnOpen = includeSensitiveOnOpen
        self.onOpenConversation = onOpenConversation
        _searchText = State(initialValue: initialSearch)
        _showSensitive = State(initialValue: includeSensitiveOnOpen)
    }

    private var filteredSections: [AppModel.MemorySection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.compactMap { section -> AppModel.MemorySection? in
            let matched = section.items.filter { $0.content.lowercased().contains(q) }
            guard !matched.isEmpty else { return nil }
            return AppModel.MemorySection(id: section.id, title: section.title, items: matched)
        }
    }

    private var pendingItems: [Memory] {
        sections.first(where: { $0.title == "待确认" })?.items ?? []
    }

    var body: some View {
        List {
            if let message {
                Section {
                    HStack(spacing: 8) {
                        Text(message).font(.footnote).foregroundStyle(.teal)
                        Spacer()
                        Button { self.message = nil } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭提示")
                    }
                }
            }

            if !loaded {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取记忆…").font(.footnote).foregroundStyle(.secondary)
                }
            } else if sections.isEmpty {
                ContentUnavailableView {
                    Label("还没有记忆", systemImage: "brain")
                } description: {
                    Text("对话中的明确陈述会出现在这里，推断的内容先进待确认。")
                } actions: {
                    Button("手动添加一条") { adding = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if filteredSections.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                ForEach(filteredSections) { section in
                    let isInbox = section.title == "待确认"
                    Section {
                        if isInbox && section.items.count > 1 && searchText.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    _Concurrency.Task { await resolveBatch(section.items, keep: true) }
                                } label: {
                                    Label(batchWorking ? "处理中…" : "全部确认 (\(section.items.count))", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                                .disabled(batchWorking)

                                Button(role: .destructive) {
                                    confirmingClearPending = true
                                } label: {
                                    Text("全部忽略")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.bordered)
                                .disabled(batchWorking)
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        }

                        ForEach(section.items) { memory in
                            MemoryRow(
                                memory: memory,
                                isInbox: isInbox,
                                isBusy: model.isRunning,
                                onResolve: resolve,
                                onEdit: { editing = memory },
                                onRequestDelete: { deleting = memory },
                                onToggleSendable: { toggleSendable(memory) },
                                onToggleSyncScope: { toggleSyncScope(memory) },
                                onOpenConversation: onOpenConversation
                            )
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("删除", role: .destructive) {
                                    if isInbox {
                                        _Concurrency.Task { await resolve(memory.id, false) }
                                    } else {
                                        deleting = memory
                                    }
                                }
                                if memory.confidence == .pending {
                                    Button("确认") {
                                        _Concurrency.Task { await resolve(memory.id, true) }
                                    }
                                    .tint(.green)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            if isInbox {
                                Text("来自对话提炼").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("记忆")
        .searchable(text: $searchText, prompt: "搜索记忆内容")
        .refreshable { await reload() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showSensitive.toggle()
                    } label: {
                        Label(
                            showSensitive ? "隐藏不发模型的条目" : "显示不发模型的条目",
                            systemImage: showSensitive ? "eye.slash" : "eye"
                        )
                    }
                    Button {
                        runExtraction()
                    } label: {
                        Label(runningExtraction ? "正在提炼…" : "立即从对话提炼记忆", systemImage: "sparkles")
                    }
                    .disabled(runningExtraction)
                } label: {
                    if runningExtraction {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .accessibilityLabel("更多记忆操作")

                Button { adding = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加记忆")
            }
        }
        .task(id: showSensitive) { await reload() }
        .onChange(of: model.memoryRevision) { _, _ in _Concurrency.Task { await reload() } }
        .sheet(isPresented: $adding) {
            ProfileEditorSheet(existingSummary: nil) { result in
                adding = false
                switch result {
                case .success(let mem):
                    if !mem.allowsModelSend && !showSensitive {
                        showSensitive = true
                        message = "已记住（含敏感信息，已自动显示「不发模型」条目）。"
                    } else {
                        message = "已记住。"
                    }
                    _Concurrency.Task { await reload() }
                case .failure(let rejection):
                    message = rejection.message
                }
            }
        }
        .sheet(item: $editing) { memory in
            MemoryEditSheet(memory: memory) { newText in
                editing = nil
                _Concurrency.Task {
                    if !(await model.editMemory(memory.id, content: newText)) {
                        message = "没有保存这次修改。"
                    }
                    await reload()
                }
            }
        }
        .confirmationDialog("删除这条记忆？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let mem = deleting {
                    _Concurrency.Task { await resolve(mem.id, false) }
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text(deleting?.content ?? "")
        }
        .confirmationDialog("忽略全部 \(pendingItems.count) 条待确认记忆？", isPresented: $confirmingClearPending, titleVisibility: .visible) {
            Button("全部忽略", role: .destructive) {
                _Concurrency.Task { await resolveBatch(pendingItems, keep: false) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func runExtraction() {
        guard !runningExtraction else { return }
        runningExtraction = true
        _Concurrency.Task {
            let summary = await model.runMemoryExtraction()
            runningExtraction = false
            if summary.storageError {
                message = "没有保存记忆，稍后可以重试。"
            } else if summary.modelError {
                message = "提炼完成（模型层暂不可用，已用规则层）。"
            } else if summary.newCandidates == 0 {
                message = "没有新的候选。"
            } else {
                message = "新增 \(summary.newCandidates) 条待确认。"
            }
            await reload()
        }
    }

    private func toggleSendable(_ memory: Memory) {
        _Concurrency.Task {
            if await model.setMemorySendable(memory.id, !memory.allowsModelSend) {
                message = memory.allowsModelSend ? "已设为「不发模型」。" : "已恢复允许发给模型。"
            } else {
                message = "没有保存这次更改，请再试一次。"
            }
            await reload()
        }
    }

    private func toggleSyncScope(_ memory: Memory) {
        _Concurrency.Task {
            let next: MemorySyncScope = memory.syncScope == .sharedWithDesktop ? .deviceOnly : .sharedWithDesktop
            if await model.setMemorySyncScope(memory.id, next) {
                message = next == .sharedWithDesktop ? "已允许同步到 Mac。" : "已改为仅保留本机。"
            } else {
                message = "含敏感信息的记忆不允许同步到桌面。"
            }
            await reload()
        }
    }

    private func resolve(_ id: UUID, _ keep: Bool) async {
        if !(await model.resolveMemory(id, keep: keep)) { message = "没有保存这次更改，请再试一次。" }
        await reload()
    }

    private func resolveBatch(_ items: [Memory], keep: Bool) async {
        guard !batchWorking else { return }
        batchWorking = true
        defer { batchWorking = false }
        var count = 0
        for item in items {
            if await model.resolveMemory(item.id, keep: keep) {
                count += 1
            }
        }
        message = keep ? "已确认 \(count) 条记忆。" : "已忽略 \(count) 条待确认记忆。"
        await reload()
    }

    private func reload() async {
        sections = await model.memorySections(includeUnsent: showSensitive)
        loaded = true
    }
}

private struct MemoryRow: View {
    let memory: Memory
    let isInbox: Bool
    let isBusy: Bool
    let onResolve: (UUID, Bool) async -> Void
    let onEdit: () -> Void
    let onRequestDelete: () -> Void
    let onToggleSendable: () -> Void
    let onToggleSyncScope: () -> Void
    let onOpenConversation: ((String) -> Void)?

    private var sourceConversationID: String? {
        guard memory.source == .conversation,
              let hash = memory.sourceRef.lastIndex(of: "#") else { return nil }
        let id = String(memory.sourceRef[..<hash]).trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(memory.content)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    if !isInbox { onEdit() }
                }

            if isInbox {
                HStack(spacing: 10) {
                    Button("确认") { _Concurrency.Task { await onResolve(memory.id, true) } }
                        .tint(.green)
                    Button("忽略") { _Concurrency.Task { await onResolve(memory.id, false) } }
                        .tint(.red)
                    Button("编辑") { onEdit() }
                        .tint(.teal)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .font(.caption.weight(.semibold))
            }

            HStack(spacing: 6) {
                confidenceBadge
                if memory.syncScope == .sharedWithDesktop {
                    Text("同步 Mac")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .background(.blue.opacity(0.14), in: Capsule())
                        .foregroundStyle(.blue)
                }
                Text(sourceLabel).font(.caption2).foregroundStyle(.secondary)
                if let cid = sourceConversationID, let onOpenConversation {
                    Button {
                        onOpenConversation(cid)
                    } label: {
                        Label(sourcePointer, systemImage: "arrow.up.right.square")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.teal)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                } else if isInbox {
                    Text(sourcePointer).font(.caption2).foregroundStyle(.tertiary)
                }
                if !memory.allowsModelSend {
                    Text("不发模型").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button { onEdit() } label: { Label("编辑内容", systemImage: "pencil") }
            Button { onToggleSendable() } label: {
                Label(memory.allowsModelSend ? "不再发给模型" : "允许发给模型", systemImage: memory.allowsModelSend ? "eye.slash" : "eye")
            }
            if memory.allowsModelSend && memory.sensitivity != .private {
                Button { onToggleSyncScope() } label: {
                    Label(
                        memory.syncScope == .sharedWithDesktop ? "改为仅保留本机" : "允许同步到 Mac",
                        systemImage: memory.syncScope == .sharedWithDesktop ? "iphone" : "desktopcomputer"
                    )
                }
            }
            if let cid = sourceConversationID, let onOpenConversation {
                Button { onOpenConversation(cid) } label: { Label("查看原对话", systemImage: "bubble.left") }
                    .disabled(isBusy)
            }
            Button { UIPasteboard.general.string = memory.content } label: { Label("复制", systemImage: "doc.on.doc") }
            Divider()
            Button(role: .destructive) {
                if isInbox {
                    _Concurrency.Task { await onResolve(memory.id, false) }
                } else {
                    onRequestDelete()
                }
            } label: { Label("删除", systemImage: "trash") }
        }
    }

    private var sourcePointer: String {
        guard let hash = memory.sourceRef.lastIndex(of: "#") else { return memory.sourceRef }
        let seq = memory.sourceRef[memory.sourceRef.index(after: hash)...]
        return "第 \(seq) 条消息"
    }

    private var confidenceBadge: some View {
        switch memory.confidence {
        case .asserted: Text("已确认").font(.caption2).padding(.horizontal, 6).background(.green.opacity(0.15), in: Capsule())
        case .inferred: Text("推断").font(.caption2).padding(.horizontal, 6).background(.yellow.opacity(0.2), in: Capsule())
        case .pending: Text("待确认").font(.caption2).padding(.horizontal, 6).background(.orange.opacity(0.2), in: Capsule())
        }
    }

    private var sourceLabel: String {
        switch memory.source {
        case .conversation: "来自对话"
        case .calendarBasic: "来自日历·基础"
        case .calendarDetailed: "来自日历·详细"
        case .reminder: "来自提醒事项"
        case .location: "来自位置"
        case .file: "来自文件"
        case .userEdit: "你手动添加"
        }
    }
}
