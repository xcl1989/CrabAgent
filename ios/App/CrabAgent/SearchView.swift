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
    @State private var selectedKind: GlobalSearch.Kind? = nil
    @State private var searching = false
    @State private var busyNotice: String?
    @State private var debounceTask: _Concurrency.Task<Void, Never>?
    @State private var activeSearchTask: _Concurrency.Task<Void, Never>?

    let onOpenConversation: (String) -> Void
    let onOpenMemories: (String?) -> Void
    var onOpenNotes: ((String?) -> Void)? = nil
    var onOpenSkills: ((String?) -> Void)? = nil
    var onOpenArtifacts: (() -> Void)? = nil
    var onOpenTodo: ((String?) -> Void)? = nil

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var availableKinds: [GlobalSearch.Kind] {
        GlobalSearch.Kind.allCases.filter { kind in hits.contains { $0.kind == kind } }
    }

    private var visibleKinds: [GlobalSearch.Kind] {
        if let selectedKind, availableKinds.contains(selectedKind) { return [selectedKind] }
        return availableKinds
    }

    var body: some View {
        NavigationStack {
            List {
                if let busyNotice {
                    Section {
                        Label(busyNotice, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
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
                    if availableKinds.count > 1 {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    filterChip("全部 \(hits.count)", active: selectedKind == nil) {
                                        selectedKind = nil
                                    }
                                    ForEach(availableKinds) { kind in
                                        let count = hits.filter { $0.kind == kind }.count
                                        filterChip("\(kind.title) \(count)", active: selectedKind == kind) {
                                            selectedKind = (selectedKind == kind) ? nil : kind
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowSeparator(.hidden)
                        }
                    }
                    if searching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在更新结果…").font(.caption).foregroundStyle(.secondary)
                        }
                        .listRowSeparator(.hidden)
                    }
                    grouped
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜对话、待办、笔记、技能、记忆")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .onChange(of: query) { _, _ in schedule() }
            .onSubmit(of: .search) { run() }
            .onDisappear {
                debounceTask?.cancel()
                activeSearchTask?.cancel()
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

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("在这里找", systemImage: "magnifyingglass")
                .font(.headline)
            Text("搜一个词，就能找到相关的对话、待办、笔记、技能、分享过的文件和助手记住的事。")
                .font(.subheadline).foregroundStyle(.secondary)
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("常用标签")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(suggestions, id: \.self) { term in
                        Button { query = term } label: {
                            HStack {
                                Image(systemName: "tag").foregroundStyle(.teal)
                                Text(term).foregroundStyle(.primary)
                                Spacer()
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 12)
        .listRowSeparator(.hidden)
    }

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
        ForEach(visibleKinds) { kind in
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
                    Text(hit.date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: "zh_CN"))))
                        .font(.caption2).foregroundStyle(.tertiary)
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
            onOpenMemories(hit.title)
        case .note:
            dismiss()
            tab = .personal
            onOpenNotes?(hit.id)
        case .skill:
            dismiss()
            tab = .personal
            onOpenSkills?(hit.title)
        case .todo:
            if let id = hit.conversationID {
                guard !model.isRunning || id == model.activeConversationID else {
                    busyNotice = "助手正在回复中，请稍候再切换到其他对话。"
                    return
                }
                dismiss()
                onOpenConversation(id)
            } else {
                dismiss()
                tab = .today
                onOpenTodo?(hit.id)
            }
        case .artifact:
            dismiss()
            tab = .personal
            onOpenArtifacts?()
        default:
            if let id = hit.conversationID {
                guard !model.isRunning || id == model.activeConversationID else {
                    busyNotice = "助手正在回复中，请稍候再切换到其他对话。"
                    return
                }
                dismiss()
                onOpenConversation(id)
            } else {
                dismiss()
            }
        }
    }

    /// Debounce keystrokes so typing does not run a search per character.
    private func schedule() {
        debounceTask?.cancel()
        if trimmed.isEmpty {
            activeSearchTask?.cancel()
            hits = []
            selectedKind = nil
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
            if let selectedKind, !result.contains(where: { $0.kind == selectedKind }) {
                self.selectedKind = nil
            }
            searching = false
        }
    }
}
