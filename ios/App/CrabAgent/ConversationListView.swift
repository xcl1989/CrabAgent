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
    @State private var showArchived = false

    var body: some View {
        NavigationStack {
        List {
            Section {
                ForEach(model.activeConversations) { conversation in
                    row(conversation)
                }
            }
            if !model.archivedConversations.isEmpty {
                Section {
                    DisclosureGroup("已归档 (\(model.archivedConversations.count))", isExpanded: $showArchived) {
                        ForEach(model.archivedConversations) { conversation in
                            row(conversation)
                        }
                    }
                }
            }
        }
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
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
        }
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
                if conversation.followUp == true {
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
            Button("删除", role: .destructive) { _Concurrency.Task { await model.delete(conversation.id) } }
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
            Button("删除", systemImage: "trash", role: .destructive) { _Concurrency.Task { await model.delete(conversation.id) } }
        }
    }
}
