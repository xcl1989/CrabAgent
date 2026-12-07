import AgentCore
import SwiftUI
import UniformTypeIdentifiers
import WorkStore

/// Shared across tabs so choosing another part of the app never hides an approval.
struct ApprovalSheet: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var pending: PendingApproval?
    @State private var resolver: CheckedContinuation<Bool, Never>?
    /// Card id of the handoff currently waiting in the transcript, if any.
    @State private var handoffCardID: UUID?

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: Binding(get: { pending != nil && pending?.toolName != "handoff_to_desktop" },
                                               set: { _ in }),
                   presenting: pending) { request in
                Button(confirmLabel(for: request)) { finish(request.requestID, true) }
                Button(cancelLabel(for: request), role: .cancel) { finish(request.requestID, false) }
            } message: { request in
                Text(request.summary)
            }
            .onAppear { model.approvals = { request in await decide(request) } }
            .onDisappear {
                model.approvals = nil
                if let pending { finish(pending.requestID, false) }
            }
            .task(id: pending?.requestID) {
                guard let pending else { return }
                do { try await _Concurrency.Task.sleep(for: .seconds(max(0, pending.expiresAt.timeIntervalSinceNow))) }
                catch { return }
                finish(pending.requestID, false)
            }
            // Tapping a desktop on the inline card resolves the pending approval.
            .onReceive(NotificationCenter.default.publisher(for: .crabHandoffPicked)) { note in
                guard let id = note.object as? UUID, let pending else { return }
                DesktopHandoffChoice.set(id)
                finish(pending.requestID, true)
            }
    }

    private var title: String {
        switch pending?.toolName {
        case "create_reminder": return "添加到提醒事项？"
        case "create_todo": return "添加这条待办？"
        case "complete_todo": return "标记这条待办已完成？"
        case "create_skill": return "保存这个技能？"
        case "run_skill_script": return "运行这个技能脚本？"
        default: return "保存这份成果？"
        }
    }

    private func confirmLabel(for request: PendingApproval) -> String {
        switch request.toolName {
        case "create_reminder": return "添加提醒"
        case "create_todo": return "添加待办"
        case "complete_todo": return "标记完成"
        case "create_skill": return "保存技能"
        case "run_skill_script": return "运行脚本"
        default: return "保存成果"
        }
    }

    private func cancelLabel(for request: PendingApproval) -> String {
        switch request.toolName {
        case "create_reminder": return "不添加"
        case "create_todo": return "不添加"
        case "complete_todo": return "取消"
        case "create_skill": return "不保存"
        case "run_skill_script": return "取消"
        default: return "不保存"
        }
    }

    private func decide(_ request: PendingApproval) async -> Bool {
        // Handoffs render as an inline card instead of a modal: the user sees
        // what will be sent, taps a computer, and the conversation continues.
        if request.toolName == "handoff_to_desktop" {
            return await withTaskCancellationHandler {
                guard !_Concurrency.Task.isCancelled, pending == nil, request.expiresAt > .now else { return false }
                return await withCheckedContinuation { continuation in
                    resolver = continuation
                    pending = request
                    let choices = model.desktops.desktops.map {
                        AppModel.TranscriptItem.HandoffChoice(id: $0.id, name: $0.name, address: $0.link.serverURL.absoluteString)
                    }
                    let item = AppModel.TranscriptItem(kind: .handoff(summary: request.summary, choices: choices, decided: false))
                    handoffCardID = item.id
                    model.appendLiveItem(item)
                }
            } onCancel: {
                _Concurrency.Task { @MainActor in finish(request.requestID, false) }
            }
        }
        return await withTaskCancellationHandler {
            guard !_Concurrency.Task.isCancelled, pending == nil, request.expiresAt > .now else { return false }
            return await withCheckedContinuation { continuation in
                resolver = continuation
                pending = request
            }
        } onCancel: {
            _Concurrency.Task { @MainActor in finish(request.requestID, false) }
        }
    }

    private func finish(_ id: String, _ approved: Bool) {
        guard let pending, pending.requestID == id else { return }
        let decision = approved && pending.expiresAt > .now
        self.pending = nil
        // Mark the card as resolved so it stops offering buttons.
        if let cardID = handoffCardID { model.resolveHandoffCard(cardID, approved: decision) }
        handoffCardID = nil
        let continuation = resolver
        resolver = nil
        continuation?.resume(returning: decision)
    }
}

extension Notification.Name {
    /// Posted by the inline handoff card with the chosen desktop id.
    static let crabHandoffPicked = Notification.Name("crabHandoffPicked")
}

/// Lets the user pick which paired desktop receives the handoff.
struct DesktopPickerSheet: View {
    let desktops: [PairedDesktop]
    let summary: String
    let onPick: (PairedDesktop?) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(summary).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                }
                Section("交给哪台电脑") {
                    ForEach(desktops) { desktop in
                        Button {
                            onPick(desktop)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(desktop.name).foregroundStyle(.primary)
                                Text(desktop.link.serverURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("转交给电脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { onPick(nil) } } }
        }
    }
}

extension View {
    func approvalSheet() -> some View { modifier(ApprovalSheet()) }
}

/// Artifacts produced in the active conversation (roadmap §2.3): newest
/// first, grouped by filename with version badges. Tap to preview; share
/// to export to Files or another app.
struct ArtifactPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [ArtifactGroup] = []
    @State private var preview: Artifact?
    @State private var previewText = ""
    @State private var shareURL: URL?

    private struct ArtifactGroup: Identifiable {
        let id: String
        let filename: String
        let format: String
        let versions: [Artifact]
    }

    var body: some View {
        List {
            if groups.isEmpty {
                ContentUnavailableView("还没有成果", systemImage: "doc.badge.plus", description: Text("让助手把内容整理成 Markdown 或 JSON 保存，会出现在这里。"))
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.versions) { artifact in
                        versionRow(artifact)
                    }
                } header: {
                    Text(verbatim: group.filename + "." + group.format)
                }
            }
        }
        .navigationTitle("成果")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Image(systemName: "folder.badge.gearshape").foregroundStyle(.secondary)
                    .accessibilityLabel("成果保存在 App 容器内")
            }
        }
        .task(id: model.transcriptRevision) { await reload() }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview {
                ArtifactPreview(artifact: preview, text: previewText, url: artifactURL(preview))
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL { ShareSheet(items: [url]) }
        }
    }

    private func reload() async {
        guard let conversationID = model.activeConversationID else { groups = []; return }
        let artifacts = (try? await model.work.read { state in
            state.artifacts.values.filter { $0.taskID.hasPrefix(conversationID + ":") }
        }) ?? []
        var byName: [String: [Artifact]] = [:]
        for a in artifacts {
            let name = a.relativePath.split(separator: "/").last.map(String.init) ?? a.id
            let stem = name.replacingOccurrences(of: ".v\(a.version).\(a.format)", with: "")
            byName["\(stem).\(a.format)", default: []].append(a)
        }
        groups = byName.map { key, list in
            let parts = key.split(separator: ".").map(String.init)
            return ArtifactGroup(
                id: key, filename: parts.dropLast().joined(separator: "."), format: parts.last ?? "",
                versions: list.sorted { $0.version > $1.version }
            )
        }
        .sorted { $0.versions.first.map(\.version) ?? 0 > $1.versions.first.map(\.version) ?? 0 }
    }

    private func versionRow(_ artifact: Artifact) -> some View {
        Button { open(artifact) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "v\(artifact.version)").font(.body.weight(.medium))
                    Text(verbatim: metaLine(artifact)).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("分享", systemImage: "square.and.arrow.up") { share(artifact) }.tint(.blue)
        }
    }

    private func metaLine(_ a: Artifact) -> String {
        let relative = Date.RelativeFormatStyle(presentation: .named).format(artifactVersionDate(a))
        return "\(a.byteCount) 字节 · \(relative)"
    }

    private func artifactVersionDate(_ a: Artifact) -> Date {
        // Artifacts carry no timestamp; use the file's modification date.
        let url = model.container.supportDirectory.appendingPathComponent(a.relativePath)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date) ?? Date()
    }

    private func open(_ artifact: Artifact) {
        let store = ArtifactStore(root: model.container.supportDirectory)
        previewText = (try? store.read(artifact)) ?? "（无法读取）"
        preview = artifact
    }

    private func artifactURL(_ artifact: Artifact) -> URL? {
        ArtifactStore(root: model.container.supportDirectory).url(for: artifact)
    }

    private func share(_ artifact: Artifact) { shareURL = artifactURL(artifact) }
}

private struct ArtifactPreview: View {
    let artifact: Artifact
    let text: String
    let url: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(artifact.format == "json" ? .system(.footnote, design: .monospaced) : .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("\(artifact.relativePath.split(separator: "/").last.map(String.init) ?? "") · v\(artifact.version)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let url {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("导出")
                    }
                }
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
