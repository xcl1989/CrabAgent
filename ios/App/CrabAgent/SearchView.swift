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
    @State private var task: _Concurrency.Task<Void, Never>?
    @FocusState private var focused: Bool
    /// Set when the user taps a conversation hit; RootView consumes it.
    let onOpenConversation: (String) -> Void
    let onOpenMemories: () -> Void
    var onOpenNotes: (() -> Void)? = nil

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    emptyState
                } else if hits.isEmpty && !searching {
                    ContentUnavailableView.search(text: trimmed)
                } else {
                    grouped
                }
            }
            .listStyle(.plain)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜对话、文件、成果、记忆")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onChange(of: query) { _, _ in schedule() }
            .onSubmit(of: .search) { run() }
            .task(id: "initial") { focused = true }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("在这里找", systemImage: "magnifyingglass")
                .font(.headline)
            Text("搜一个词，就能找到相关的对话、分享过的文件、做出来的成果，以及助手记住的事。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { term in
                    Button { query = term; run() } label: {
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
        case .note: "note.text"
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
            onOpenNotes?()
        default:
            if let id = hit.conversationID {
                dismiss()
                onOpenConversation(id)
            }
        }
    }

    /// Debounce keystrokes so typing does not run a search per character.
    private func schedule() {
        task?.cancel()
        task = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .milliseconds(180))
            guard !_Concurrency.Task.isCancelled else { return }
            await MainActor.run { run() }
        }
    }

    private func run() {
        let q = trimmed
        guard !q.isEmpty else { hits = []; return }
        searching = true
        _Concurrency.Task {
            let result = await model.search(q)
            guard q == trimmed else { return }
            hits = result
            searching = false
        }
    }
}
