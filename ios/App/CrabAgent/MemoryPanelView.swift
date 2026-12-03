import AgentCore
import ContextLayer
import SwiftUI

/// Memory panel (design §6.1): pending inbox on top, then the four layers.
/// Every row shows confidence and source so the user can audit what is
/// known. Extraction (roadmap §2.1) lands in the inbox; the user settles
/// each candidate with one tap. A pending candidate's `content` *is* the
/// sentence it was mined from, and `sourceRef` points at the message.
struct MemoryPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var sections: [AppModel.MemorySection] = []
    @State private var showSensitive = false
    @State private var runningExtraction = false
    @State private var message: String?

    var body: some View {
        List {
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            if sections.isEmpty {
                ContentUnavailableView("还没有记忆", systemImage: "brain", description: Text("对话中的明确陈述会出现在这里，推断的内容先进待确认。"))
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { memory in
                        MemoryRow(memory: memory, isInbox: section.title == "待确认", onResolve: resolve)
                            .swipeActions(edge: .trailing) {
                                Button("删除", role: .destructive) {
                                    _Concurrency.Task { await resolve(memory.id, false) }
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
                        if section.title == "待确认" {
                            Text("来自对话提炼").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .navigationTitle("记忆")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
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
                } label: {
                    if runningExtraction { ProgressView() } else { Image(systemName: "sparkles") }
                }
                .disabled(runningExtraction)
                .accessibilityLabel("立即提炼记忆")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $showSensitive) { Text("显示不发模型的条目") }
                    .toggleStyle(.button)
            }
        }
        .task(id: showSensitive) { await reload() }
        .onChange(of: model.memoryRevision) { _, _ in _Concurrency.Task { await reload() } }
    }

    private func resolve(_ id: UUID, _ keep: Bool) async {
        if !(await model.resolveMemory(id, keep: keep)) { message = "没有保存这次更改，请再试一次。" }
        await reload()
    }

    private func reload() async {
        sections = await model.memorySections(includeUnsent: showSensitive)
    }
}

private struct MemoryRow: View {
    let memory: Memory
    let isInbox: Bool
    let onResolve: (UUID, Bool) async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(memory.content).font(.body)
            if isInbox {
                HStack(spacing: 8) {
                    Button("确认") { _Concurrency.Task { await onResolve(memory.id, true) } }
                        .tint(.green)
                    Button("否决") { _Concurrency.Task { await onResolve(memory.id, false) } }
                        .tint(.red)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            HStack(spacing: 6) {
                confidenceBadge
                Text(sourceLabel).font(.caption2).foregroundStyle(.secondary)
                if isInbox {
                    Text(sourcePointer).font(.caption2).foregroundStyle(.tertiary)
                }
                if !memory.allowsModelSend {
                    Text("不发模型").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    /// `conversation#seq` → "conv-…#12" shown compactly so the user can
    /// find the turn it came from.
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
