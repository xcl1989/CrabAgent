import AgentCore
import SwiftUI
import UniformTypeIdentifiers
import WorkStore

/// Shared across tabs so choosing another part of the app never hides an approval.
struct ApprovalSheet: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var pending: PendingApproval?
    @State private var resolver: CheckedContinuation<Bool, Never>?

    func body(content: Content) -> some View {
        content
            .alert(pending?.toolName == "create_reminder" ? "添加到提醒事项？" : "保存这份成果？",
                   isPresented: Binding(get: { pending != nil }, set: { _ in }), presenting: pending) { request in
                Button(request.toolName == "create_reminder" ? "添加提醒" : "保存成果") { finish(request.requestID, true) }
                Button(request.toolName == "create_reminder" ? "不添加" : "不保存", role: .cancel) { finish(request.requestID, false) }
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
    }

    private func decide(_ request: PendingApproval) async -> Bool {
        await withTaskCancellationHandler {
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
        let continuation = resolver
        resolver = nil
        continuation?.resume(returning: decision)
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
