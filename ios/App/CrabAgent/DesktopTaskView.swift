import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// One desktop task: result summary, artifacts, export. Read-only apart from
/// "open artifact" — no edits happen on the phone.
struct DesktopTaskView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: DesktopTask
    @State private var current: DesktopTask
    @State private var artifacts: [DesktopArtifact] = []
    @State private var loading = true
    @State private var error: String?
    @State private var exporting: DesktopArtifact?
    @State private var exportURL: URL?

    private var link: DesktopLink { model.desktop }

    init(task: DesktopTask) {
        self.task = task
        _current = State(initialValue: task)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(current.title).font(.headline)
                    HStack {
                        Text(current.label).foregroundStyle(current.isOpen ? Color.accentColor : Color.secondary)
                        Spacer()
                        if let source = current.source, source == "mobile" { Text("来自手机").foregroundStyle(.secondary) }
                    }.font(.caption)
                    if let summary = current.resultSummary, !summary.isEmpty {
                        Text(summary).font(.body).textSelection(.enabled)
                    }
                    if let warning = current.warningSummary, !warning.isEmpty {
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                            .accessibilityIdentifier("desktop-task-warning")
                    }
                }
                Section("成果") {
                    if loading { ProgressView() }
                    else if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
                    else if artifacts.isEmpty { Text("还没有产出文件").foregroundStyle(.secondary).font(.footnote) }
                    ForEach(artifacts) { artifact in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artifact.fileName).lineLimit(1)
                                if let version = artifact.version {
                                    Text("v\(version) · \(artifact.status)").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if exporting?.id == artifact.id {
                                ProgressView()
                            } else if artifact.isAvailable {
                                Button { Task { await export(artifact) } } label: { Image(systemName: "square.and.arrow.up") }
                                    .accessibilityLabel("导出 \(artifact.fileName)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { await load() }
            .sheet(item: Binding(get: { exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { item in
                ShareLink(item: item.url)
            }
        }
    }

    private struct ShareItem: Identifiable { let id = UUID(); let url: URL }

    private func load() async {
        do {
            // The list may hold a snapshot taken before the run ended; re-read.
            if let fresh = try? await link.task(id: task.id) { current = fresh }
            artifacts = try await link.artifacts(taskID: task.id)
            error = nil
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func export(_ artifact: DesktopArtifact) async {
        exporting = artifact
        defer { exporting = nil }
        do {
            let data = try await link.download(artifact: artifact)
            let name = artifact.fileName
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            exportURL = url
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}
