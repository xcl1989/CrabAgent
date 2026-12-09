import AgentCore
import ContextLayer
import SwiftUI
import WorkStore

/// Global search (tools roadmap §2.3): one field, grouped results across
/// conversations / documents / artifacts / memories. Pure local read; no
/// network, no model.
///
/// Opened from Today (magnifier) and Profile ("搜索"). Tapping a result
/// routes to the owning conversation or surface.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var tab: RootView.Tab
    @State private var query = ""
    @State private var hits: [GlobalSearch.Hit] = []
    @State private var searching = false
    @State private var searchPresented = false
    @State private var debounceTask: _Concurrency.Task<Void, Never>?
    @State private var activeSearchTask: _Concurrency.Task<Void, Never>?
    /// Set when the user taps a conversation hit; RootView consumes it.
    let onOpenConversation: (String) -> Void
    let onOpenMemories: () -> Void
    var onOpenNotes: ((String?) -> Void)? = nil
    var onOpenSkills: (() -> Void)? = nil
    var onOpenTodo: (() -> Void)? = nil

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    emptyState
                } else if searching && hits.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("正在搜索…")
                        Spacer()
                    }
                    .padding(.vertical, 24)
                    .listRowSeparator(.hidden)
                } else if hits.isEmpty {
                    ContentUnavailableView.search(text: trimmed)
                } else {
                    grouped
                }
            }
            .listStyle(.plain)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searchPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜对话、待办、笔记、技能、记忆")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onChange(of: query) { _, _ in schedule() }
            .onSubmit(of: .search) { run() }
            .task(id: "initial") { searchPresented = true }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("在这里找", systemImage: "magnifyingglass")
                .font(.headline)
            Text("搜一个词，就能找到相关的对话、待办、笔记、技能、分享过的文件和助手记住的事。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { term in
                    Button { query = term } label: {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                            Text(term).foregroundStyle(.primary)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 12)
        .listRowSeparator(.hidden)
    }

    /// Recent tags are the best "try this" hints: they are the user's own
    /// vocabulary. Falls back to nothing when the archive has not run yet.
    private var suggestions: [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for conversation in model.activeConversations {
            for tag in conversation.tags where seen.insert(tag).inserted {
                out.append(tag)
                if out.count == 5 { return out }
            }
        }
        return out
    }

    private var grouped: some View {
        ForEach(GlobalSearch.Kind.allCases) { kind in
            let items = hits.filter { $0.kind == kind }
            if !items.isEmpty {
                Section {
                    ForEach(items) { hit in row(hit) }
                } header: {
                    HStack(spacing: 6) {
                        Image(systemName: icon(kind)).font(.caption)
                        Text("\(kind.title) · \(items.count)")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func icon(_ kind: GlobalSearch.Kind) -> String {
        switch kind {
        case .conversation: "bubble.left"
        case .todo: "checklist"
        case .note: "note.text"
        case .skill: "wand.and.stars"
        case .document: "doc.fill"
        case .artifact: "doc.richtext"
        case .memory: "checkmark.bubble"
        }
    }

    private func row(_ hit: GlobalSearch.Hit) -> some View {
        Button { open(hit) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(hit.title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                if let snippet = hit.snippet, snippet != hit.title {
                    Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 8) {
                    Text(hit.date, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                    if !hit.tags.isEmpty { TagRow(tags: hit.tags, max: 3, compact: true) }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("search-hit-\(hit.kind.rawValue)")
    }

    private func open(_ hit: GlobalSearch.Hit) {
        switch hit.kind {
        case .memory:
            dismiss()
            tab = .personal
            onOpenMemories()
        case .note:
            dismiss()
            tab = .personal
            onOpenNotes?(hit.id)
        case .skill:
            dismiss()
            tab = .personal
            onOpenSkills?()
        case .todo:
            dismiss()
            if let id = hit.conversationID {
                onOpenConversation(id)
            } else {
                tab = .today
                onOpenTodo?()
            }
        default:
            if let id = hit.conversationID {
                dismiss()
                onOpenConversation(id)
            }
        }
    }

    /// Debounce keystrokes so typing does not run a search per character.
    private func schedule() {
        debounceTask?.cancel()
        if trimmed.isEmpty {
            activeSearchTask?.cancel()
            hits = []
            searching = false
            return
        }
        debounceTask = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .milliseconds(180))
            guard !_Concurrency.Task.isCancelled else { return }
            await MainActor.run { run() }
        }
    }

    private func run() {
        debounceTask?.cancel()
        activeSearchTask?.cancel()
        let q = trimmed
        guard !q.isEmpty else { hits = []; searching = false; return }
        searching = true
        activeSearchTask = _Concurrency.Task {
            let result = await model.search(q)
            guard !_Concurrency.Task.isCancelled, q == trimmed else { return }
            hits = result
            searching = false
        }
    }
}
