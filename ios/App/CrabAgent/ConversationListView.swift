import AgentCore
import SwiftUI
import WorkStore

/// Conversation list (roadmap §2.2): active on top, archived in a
/// disclosure section; swipe to archive/delete, context menu to rename.
/// Deleting is refused by the store while a task in that conversation is
/// still running; the model surfaces the reason through `lastError`.
struct ConversationListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: Conversation?
    @State private var newName = ""
    @State private var deleting: Conversation?
    @State private var showArchived = false
    @State private var searchText = ""
    @State private var followUpOnly = false

    private var hasFollowUps: Bool {
        model.activeConversations.contains { model.isFollowUp($0.id) }
    }

    private func matches(_ conversation: Conversation) -> Bool {
        if followUpOnly && !model.isFollowUp(conversation.id) { return false }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        return conversation.title.lowercased().contains(q)
            || (conversation.summary?.lowercased().contains(q) ?? false)
            || conversation.tags.contains(where: { $0.lowercased().contains(q) })
    }

    private var filteredActive: [Conversation] {
        model.activeConversations.filter(matches)
    }

    private var filteredArchived: [Conversation] {
        model.archivedConversations.filter(matches)
    }

    var body: some View {
        NavigationStack {
        List {
            if hasFollowUps {
                Section {
                    HStack(spacing: 8) {
                        filterChip("全部 \(model.activeConversations.count)", active: !followUpOnly) {
                            followUpOnly = false
                        }
                        let followCount = model.activeConversations.filter { model.isFollowUp($0.id) }.count
                        filterChip("跟进中 \(followCount)", active: followUpOnly) {
                            followUpOnly.toggle()
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }
            }
            if filteredActive.isEmpty && filteredArchived.isEmpty {
                ContentUnavailableView.search(text: searchText.isEmpty ? "跟进中" : searchText)
            } else {
                if !filteredActive.isEmpty {
                    Section {
                        ForEach(filteredActive) { conversation in
                            row(conversation)
                        }
                    }
                }
                if !filteredArchived.isEmpty {
                    Section {
                        DisclosureGroup(
                            "已归档 (\(filteredArchived.count))",
                            isExpanded: Binding(
                                get: { showArchived || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                                set: { showArchived = $0 }
                            )
                        ) {
                            ForEach(filteredArchived) { conversation in
                                row(conversation)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索对话标题、摘要或标签")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("完成") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { _Concurrency.Task { await model.newConversation(); dismiss() } } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("新建对话")
                    .disabled(model.isRunning)
            }
        }
        .task { await model.reloadConversations() }
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("标题", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let id = renaming?.id { _Concurrency.Task { await model.rename(id, to: newName) } }
                renaming = nil
            }
        }
        .confirmationDialog(
            "删除这段对话？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除对话", role: .destructive) {
                if let id = deleting?.id { _Concurrency.Task { await model.delete(id) } }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("「\(deleting?.title ?? "")」中的消息与关联附件将从本机移除，无法恢复。")
        }
        }
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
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

    private func row(_ conversation: Conversation) -> some View {
        let isActive = conversation.id == model.activeConversationID
        return Button {
            _Concurrency.Task { await model.activate(conversation.id) }
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: conversation.documentIDs.isEmpty ? "bubble.left" : "doc.text")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.title)
                        .font(.body.weight(isActive ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(isActive ? .primary : .secondary)
                    if let summary = conversation.summary, !summary.isEmpty, summary != conversation.title {
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(conversation.lastActiveAt, style: .relative)
                            .font(.caption2).foregroundStyle(.secondary)
                        TagRow(tags: conversation.tags, max: 3, compact: true)
                    }
                }
                Spacer()
                if model.isFollowUp(conversation.id) {
                    Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
                }
                if isActive {
                    Image(systemName: "checkmark").font(.caption).foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isRunning)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", role: .destructive) { deleting = conversation }
            if conversation.archived {
                Button("取消归档") { _Concurrency.Task { await model.setArchived(conversation.id, false) } }.tint(.green)
            } else {
                Button("归档") { _Concurrency.Task { await model.setArchived(conversation.id, true) } }.tint(.orange)
            }
        }
        .contextMenu {
            Button("重命名", systemImage: "pencil") {
                renaming = conversation
                newName = conversation.title
            }
            if conversation.archived {
                Button("取消归档", systemImage: "tray.and.arrow.up") { _Concurrency.Task { await model.setArchived(conversation.id, false) } }
            } else {
                Button("归档", systemImage: "archivebox") { _Concurrency.Task { await model.setArchived(conversation.id, true) } }
            }
            Button("删除", systemImage: "trash", role: .destructive) { deleting = conversation }
        }
    }
}
