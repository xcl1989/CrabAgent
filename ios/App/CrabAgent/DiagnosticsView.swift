import AgentCore
import SwiftUI
import UIKit
import WorkStore

/// Settings → 存储与维护.
/// Surfaces local storage footprint, search index rebuild, and a sanitized
/// diagnostic report (never exports API keys, JWTs, memories, or chat bodies).
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var stats: WorkStorageStats?
    @State private var diskBytes: Int64?
    @State private var notice: String?
    @State private var noticeIsError = false
    @State private var copied = false
    @State private var busy = false
    @State private var fmTesting = false
    @State private var fmLines: [String] = []
    @State private var fmCopied = false

    var body: some View {
        List {
            Section("本机数据") {
                LabeledContent("占用空间", value: diskBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "计算中…")
                if let s = stats {
                    LabeledContent("对话 / 消息", value: "\(s.conversations) / \(s.messages)")
                    LabeledContent("待办 / 笔记", value: "\(s.todos) / \(s.notes)")
                    LabeledContent("文档 / 成果", value: "\(s.documents) / \(s.artifacts)")
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在统计本机数据…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            Section("维护") {
                Button {
                    _Concurrency.Task { await rebuildIndexes() }
                } label: {
                    Label(busy ? "正在处理…" : "重建搜索索引", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(busy)

                Button {
                    UIPasteboard.general.string = sanitizedReport()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    copied = true
                    _Concurrency.Task {
                        try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制诊断报告" : "复制诊断报告", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(diskBytes == nil)

                ShareLink(item: sanitizedReport()) {
                    Label("导出诊断报告", systemImage: "square.and.arrow.up")
                }
                .disabled(diskBytes == nil)
            }

            Section {
                Button {
                    _Concurrency.Task { await runFoundationModelsProbe() }
                } label: {
                    HStack(spacing: 8) {
                        Label(fmTesting ? "正在测试苹果端侧模型…" : "测试苹果端侧模型", systemImage: "cpu")
                        if fmTesting {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(fmTesting)

                if !fmLines.isEmpty {
                    let output = fmLines.joined(separator: "\n")
                    Text(output)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)

                    Button {
                        UIPasteboard.general.string = output
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        fmCopied = true
                        _Concurrency.Task {
                            try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                            fmCopied = false
                        }
                    } label: {
                        Label(fmCopied ? "已复制测试结果" : "复制测试结果", systemImage: fmCopied ? "checkmark" : "doc.on.doc")
                    }
                }
            } header: {
                Text("苹果端侧模型 (FoundationModels)")
            } footer: {
                Text("实测当前设备的 SystemLanguageModel（端侧）与 PrivateCloudComputeLanguageModel（PCC）可用性、中文回答、结构化提取和工具调用。")
            }

            if let notice {
                Section {
                    Label(notice, systemImage: noticeIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(noticeIsError ? .orange : .teal)
                }
            }
        }
        .navigationTitle("存储与维护")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        let supportDir = model.container.supportDirectory
        async let fetchedStats = model.storageStats()
        async let computedBytes: Int64 = _Concurrency.Task.detached(priority: .utility) {
            Self.computeDirectoryBytes(supportDir)
        }.value
        stats = await fetchedStats
        diskBytes = await computedBytes
    }

    private func rebuildIndexes() async {
        busy = true
        defer { busy = false }
        let ok = await model.rebuildSearchIndex()
        SpotlightIndexer.reindexAll(notes: model.notes, conversations: model.activeConversations)
        await reload()
        noticeIsError = !ok
        notice = ok ? "已重建搜索索引。" : "重建索引失败，请稍后重试。"
    }

    private func runFoundationModelsProbe() async {
        fmTesting = true
        fmLines = []
        defer { fmTesting = false }
        await FoundationModelsProbe.run { line in
            fmLines.append(line)
        }
    }

    private func sanitizedReport() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        var lines = [
            "CrabAgent iOS Diagnostic Report (Sanitized)",
            "App Version: \(version) (\(build))",
            "Disk Footprint: \(ByteCountFormatter.string(fromByteCount: diskBytes ?? 0, countStyle: .file))",
            "Configured Providers: \(model.providers.all.count)",
            "Paired Desktops: \(model.desktops.desktops.count)",
        ]
        if let s = stats {
            lines.append("Schema: v\(s.schemaVersion) (conversations=\(s.conversations), messages=\(s.messages), todos=\(s.todos), notes=\(s.notes), docs=\(s.documents), artifacts=\(s.artifacts), fts=\(s.ftsRows))")
        }
        return lines.joined(separator: "\n")
    }

    private nonisolated static func computeDirectoryBytes(_ url: URL) -> Int64 {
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
