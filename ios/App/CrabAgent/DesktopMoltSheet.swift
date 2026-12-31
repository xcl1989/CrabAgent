import AgentCore
import SwiftUI
import UIKit

// MARK: - Unified Diff Renderer

struct UnifiedDiffView: View {
    let diffText: String

    private struct DiffLine: Identifiable {
        let id: Int
        let text: String
        let kind: Kind

        enum Kind { case added, removed, hunk, meta, context }
    }

    private var lines: [DiffLine] {
        diffText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
            .map { idx, raw in
                let line = String(raw)
                let kind: DiffLine.Kind
                if line.hasPrefix("+++") || line.hasPrefix("---") {
                    kind = .meta
                } else if line.hasPrefix("@@") {
                    kind = .hunk
                } else if line.hasPrefix("+") {
                    kind = .added
                } else if line.hasPrefix("-") {
                    kind = .removed
                } else {
                    kind = .context
                }
                return DiffLine(id: idx, text: line, kind: kind)
            }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(foreground(for: line.kind))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1.5)
                        .background(background(for: line.kind))
                }
            }
            .textSelection(.enabled)
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func foreground(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .hunk: return .teal
        case .meta: return .secondary
        case .context: return .primary
        }
    }

    private func background(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.10)
        case .removed: return Color.red.opacity(0.10)
        case .hunk: return Color.teal.opacity(0.08)
        case .meta, .context: return .clear
        }
    }
}

// MARK: - Session Molts Sheet (Per-turn Snapshots & Diff & Rollback)

struct DesktopSessionMoltsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let sessionID: String
    let desktopName: String

    @State private var molts: [DesktopMolt] = []
    @State private var loading = true
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            List {
                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.teal)
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if loading && molts.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在读取文件快照…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if molts.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "暂无文件快照",
                            systemImage: "clock.arrow.circlepath",
                            description: Text("当桌面 Agent 在此会话修改工作区文件时，系统会自动创建每轮恢复快照（Molt）。")
                        )
                    }
                } else {
                    Section {
                        ForEach(molts) { molt in
                            NavigationLink {
                                DesktopMoltDiffDetailView(
                                    link: link,
                                    sessionID: sessionID,
                                    molt: molt,
                                    desktopName: desktopName
                                ) { restoredCount in
                                    notice = "已回滚快照「\(molt.displayTitle)」，恢复 \(restoredCount) 个文件"
                                    _Concurrency.Task { await load() }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(molt.displayTitle)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    HStack(spacing: 8) {
                                        Label("\(molt.fileCount) 个文件", systemImage: "doc.text")
                                        if !molt.method.isEmpty {
                                            Text(molt.method)
                                        }
                                        if let ts = molt.createdAt {
                                            Text(Self.shortTime(ts))
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    } header: {
                        Text("\(desktopName) · 共 \(molts.count) 个恢复点")
                    } footer: {
                        Text("点开任意快照可查看与当前工作区的逐行 Diff，并可安全回滚到修改前状态。")
                    }
                }
            }
            .navigationTitle("文件改动与回滚")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        _Concurrency.Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading)
                }
            }
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            molts = try await link.fetchSessionMolts(sessionID: sessionID)
        } catch {
            self.error = error.localizedDescription
        }
    }

    fileprivate static func shortTime(_ iso: String) -> String {
        if iso.count >= 16 {
            return String(iso.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }
        return iso
    }
}

private struct DesktopMoltDiffDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let sessionID: String
    let molt: DesktopMolt
    let desktopName: String
    let onRolledBack: (Int) -> Void

    @State private var diffs: [DesktopFileDiff] = []
    @State private var loading = true
    @State private var rollingBack = false
    @State private var confirmingRollback = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(molt.displayTitle).font(.headline)
                    HStack(spacing: 8) {
                        Text("快照 \(molt.moltID.prefix(8))").monospaced()
                        Text("·")
                        Text("\(molt.fileCount) 个保护文件")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if !molt.workspace.isEmpty {
                        Text(molt.workspace).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if loading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在计算文件差异…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if diffs.isEmpty {
                Section {
                    Label("工作区当前文件与该快照一致，无未恢复差异。", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("与当前工作区的差异（\(diffs.count) 个文件）") {
                    ForEach(diffs) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "doc.plaintext")
                                    .font(.caption)
                                    .foregroundStyle(.teal)
                                Text(item.file)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .lineLimit(2)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = item.diff
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            UnifiedDiffView(diffText: item.diff)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        confirmingRollback = true
                    } label: {
                        HStack {
                            if rollingBack { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.uturn.backward.circle.fill") }
                            Text(rollingBack ? "正在恢复工作区文件…" : "回滚到此快照")
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .disabled(rollingBack)
                } footer: {
                    Text("将恢复 \(desktopName) 工作区中该快照记录的文件至修改前状态。")
                }
            }
        }
        .navigationTitle("快照差异")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadDiff() }
        .confirmationDialog("确认回滚工作区文件？", isPresented: $confirmingRollback, titleVisibility: .visible) {
            Button("确认回滚（\(diffs.count) 个文件）", role: .destructive) {
                _Concurrency.Task { await runRollback() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会覆盖 \(desktopName) 上这 \(diffs.count) 个文件的当前修改。")
        }
    }

    private func loadDiff() async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            let resp = try await link.fetchMoltDiff(sessionID: sessionID, moltID: molt.moltID)
            diffs = resp.diffs
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runRollback() async {
        rollingBack = true
        defer { rollingBack = false }
        error = nil
        do {
            let resp = try await link.rollbackMolt(sessionID: sessionID, moltID: molt.moltID)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onRolledBack(resp.restored)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Task Run Recovery Sheet (`/api/tasks/{id}/runs/{run_id}/changes|rollback`)

struct DesktopRunRecoverySheet: View {
    @Environment(\.dismiss) private var dismiss
    let link: DesktopLink
    let taskID: Int
    let runs: [DesktopRunInfo]
    let sourceSession: String?
    let desktopName: String
    let onRolledBack: (String) -> Void

    @State private var selectedRunID: Int
    @State private var changesResp: DesktopRunChangesResponse?
    @State private var diffByMolt: [String: [DesktopFileDiff]] = [:]
    @State private var loading = true
    @State private var rollingBack = false
    @State private var confirmingRollback = false
    @State private var pendingConflicts: [DesktopRollbackConflict] = []
    @State private var confirmingForceRollback = false
    @State private var error: String?

    init(
        link: DesktopLink,
        taskID: Int,
        runs: [DesktopRunInfo],
        sourceSession: String?,
        desktopName: String,
        onRolledBack: @escaping (String) -> Void
    ) {
        self.link = link
        self.taskID = taskID
        self.runs = runs
        self.sourceSession = sourceSession
        self.desktopName = desktopName
        self.onRolledBack = onRolledBack
        _selectedRunID = State(initialValue: runs.first?.id ?? 0)
    }

    private var changedFiles: [DesktopRunFileChange] {
        (changesResp?.changes ?? []).filter(\.changed)
    }

    var body: some View {
        NavigationStack {
            List {
                if runs.count > 1 {
                    Section("选择执行记录") {
                        Picker("执行批次", selection: $selectedRunID) {
                            ForEach(runs) { run in
                                Text("Run #\(run.id) · \(run.status)").tag(run.id)
                            }
                        }
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if !pendingConflicts.isEmpty {
                    Section {
                        ForEach(pendingConflicts) { conflict in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(conflict.file)
                                    .font(.caption.monospaced().weight(.semibold))
                                Text(conflict.reason)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Button(role: .destructive) {
                            confirmingForceRollback = true
                        } label: {
                            Label("已知晓冲突，强制回滚", systemImage: "exclamationmark.arrow.circlepath")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(rollingBack)
                    } header: {
                        Text("检测到后续修改冲突")
                    }
                }

                if loading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在检查本轮文件改动…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let resp = changesResp {
                    if resp.changes.isEmpty {
                        Section {
                            ContentUnavailableView(
                                "本次执行无文件改动记录",
                                systemImage: "checkmark.shield",
                                description: Text("该 Run 没有修改受保护的工作区文件，或未生成恢复点。")
                            )
                        }
                    } else {
                        Section("受保护文件（\(resp.changes.count)）") {
                            ForEach(resp.changes) { ch in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(statusBadge(ch.status))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(statusColor(ch.status).opacity(0.15), in: Capsule())
                                            .foregroundStyle(statusColor(ch.status))
                                        Text(ch.file)
                                            .font(.caption.monospaced().weight(.medium))
                                            .lineLimit(2)
                                    }
                                    if let diff = diffFor(change: ch) {
                                        UnifiedDiffView(diffText: diff)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        if !changedFiles.isEmpty {
                            Section {
                                Button(role: .destructive) {
                                    confirmingRollback = true
                                } label: {
                                    HStack {
                                        if rollingBack { ProgressView().controlSize(.small) }
                                        else { Image(systemName: "arrow.uturn.backward.circle.fill") }
                                        Text(rollingBack ? "正在回滚…" : "撤销 Run #\(selectedRunID) 的文件改动")
                                    }
                                    .frame(maxWidth: .infinity, alignment: .center)
                                }
                                .disabled(rollingBack)
                            } footer: {
                                Text("若文件在本次执行后又被修改，系统会先拦下并展示冲突，不会静默覆盖。")
                            }
                        }
                    }
                }
            }
            .navigationTitle("文件改动与回滚")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        _Concurrency.Task { await loadChanges() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading)
                }
            }
            .task(id: selectedRunID) { await loadChanges() }
            .confirmationDialog("撤销本次执行的文件改动？", isPresented: $confirmingRollback, titleVisibility: .visible) {
                Button("撤销改动（\(changedFiles.count) 个文件）", role: .destructive) {
                    _Concurrency.Task { await executeRollback(force: false) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将把 \(desktopName) 上这 \(changedFiles.count) 个文件恢复到 Run #\(selectedRunID) 执行前的状态。")
            }
            .confirmationDialog("确定强制回滚吗？", isPresented: $confirmingForceRollback, titleVisibility: .visible) {
                Button("强制覆盖回滚", role: .destructive) {
                    _Concurrency.Task { await executeRollback(force: true) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这会覆盖后续轮次对冲突文件的修改，且无法自动撤销。")
            }
        }
    }

    private func loadChanges() async {
        guard selectedRunID > 0 else { loading = false; return }
        loading = true
        defer { loading = false }
        error = nil
        pendingConflicts = []
        do {
            let resp = try await link.fetchRunChanges(taskID: taskID, runID: selectedRunID)
            changesResp = resp
            if let sid = sourceSession, !sid.isEmpty {
                let uniqueMolts = Set(resp.changes.filter(\.changed).map(\.moltID))
                var collected: [String: [DesktopFileDiff]] = [:]
                for mid in uniqueMolts {
                    if let d = try? await link.fetchMoltDiff(sessionID: sid, moltID: mid) {
                        collected[mid] = d.diffs
                    }
                }
                diffByMolt = collected
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func executeRollback(force: Bool) async {
        rollingBack = true
        defer { rollingBack = false }
        error = nil
        do {
            let res = try await link.rollbackRun(taskID: taskID, runID: selectedRunID, force: force)
            if res.status == "conflict" && !res.conflicts.isEmpty {
                pendingConflicts = res.conflicts
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let summary = res.restored.isEmpty
                ? "无须回滚（文件已与快照一致）"
                : "已回滚 Run #\(selectedRunID)，恢复 \(res.restored.count) 个文件"
            onRolledBack(summary)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func diffFor(change: DesktopRunFileChange) -> String? {
        diffByMolt[change.moltID]?.first(where: { $0.file == change.file })?.diff
    }

    private func statusBadge(_ status: String) -> String {
        switch status {
        case "created": return "新增"
        case "modified": return "修改"
        case "unchanged": return "未变"
        default: return status
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "created": return .green
        case "modified": return .orange
        default: return .secondary
        }
    }
}
