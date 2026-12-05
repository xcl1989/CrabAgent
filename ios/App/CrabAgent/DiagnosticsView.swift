import AgentCore
import SwiftUI
import WorkStore

/// Settings → 诊断与存储 (upgrade design Phase 4.3).
/// Surfaces SQLite v2/FTS5 metrics, container footprint, index rebuild,
/// desktop memory sync, and a sanitized diagnostic report (never exports
/// API keys, JWTs, memories, or chat bodies).
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var stats: WorkStorageStats?
    @State private var diskBytes: Int64 = 0
    @State private var notice: String?
    @State private var busy = false

    var body: some View {
        List {
            Section("存储引擎") {
                LabeledContent("数据库架构", value: stats.map { "SQLite v\($0.schemaVersion)（分表 + WAL + FTS5）" } ?? "内存模式")
                LabeledContent("占用空间", value: ByteCountFormatter.string(fromByteCount: diskBytes, countStyle: .file))
                if let s = stats {
                    LabeledContent("对话 / 消息", value: "\(s.conversations) / \(s.messages)")
                    LabeledContent("待办 / 笔记", value: "\(s.todos) / \(s.notes)")
                    LabeledContent("导入文档 / 成果", value: "\(s.documents) / \(s.artifacts)")
                    LabeledContent("全文索引条目", value: "\(s.ftsRows)")
                }
            }

            Section("维护与协同") {
                Button {
                    _Concurrency.Task { await rebuildIndexes() }
                } label: {
                    Label(busy ? "正在处理…" : "重建全文检索与 Spotlight 索引", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(busy)

                if model.desktops.hasDesktop {
                    Button {
                        _Concurrency.Task { await syncMemories() }
                    } label: {
                        Label("立即与 Mac 同步共享记忆", systemImage: "arrow.left.arrow.right.circle")
                    }
                    .disabled(busy)
                }

                ShareLink(item: sanitizedReport()) {
                    Label("导出脱敏诊断报告", systemImage: "square.and.arrow.up")
                }
            }

            if let notice {
                Section {
                    Text(notice).font(.footnote).foregroundStyle(.teal)
                }
            }
        }
        .navigationTitle("诊断与存储")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        stats = await model.storageStats()
        diskBytes = computeDirectoryBytes(model.container.supportDirectory)
    }

    private func rebuildIndexes() async {
        busy = true
        defer { busy = false }
        let ok = await model.rebuildSearchIndex()
        SpotlightIndexer.reindexAll(notes: model.notes, conversations: model.activeConversations)
        await reload()
        notice = ok ? "已重建 SQLite FTS5 与系统 Spotlight 索引。" : "重建索引失败。"
    }

    private func syncMemories() async {
        busy = true
        defer { busy = false }
        do {
            let report = try await model.syncMemoriesWithDesktop()
            notice = "同步完成：上传 \(report.pushed) 条，拉取 \(report.pulled) 条" + (report.conflicts > 0 ? "，\(report.conflicts) 条冲突已进待确认收件箱。" : "。")
        } catch let e as DesktopLinkError {
            notice = e.message
        } catch {
            notice = "同步失败：\(error.localizedDescription)"
        }
    }

    private func sanitizedReport() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        var lines = [
            "CrabAgent iOS Diagnostic Report (Sanitized)",
            "App Version: \(version) (\(build))",
            "Disk Footprint: \(ByteCountFormatter.string(fromByteCount: diskBytes, countStyle: .file))",
            "Configured Providers: \(model.providers.all.count)",
            "Paired Desktops: \(model.desktops.desktops.count)",
        ]
        if let s = stats {
            lines.append("Schema: v\(s.schemaVersion) (conversations=\(s.conversations), messages=\(s.messages), todos=\(s.todos), notes=\(s.notes), docs=\(s.documents), artifacts=\(s.artifacts), fts=\(s.ftsRows))")
        }
        return lines.joined(separator: "\n")
    }

    private func computeDirectoryBytes(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
