import AgentCore
import SwiftUI
import UniformTypeIdentifiers
import WorkStore

/// Decision payload posted by an `InlineApprovalCard` back to `ApprovalSheet`.
struct InlineApprovalDecision {
    let requestID: String
    let approved: Bool
    /// When non-nil and `approved == true`, permanently trusts this skill so
    /// future `run_skill_script` calls for it run without asking.
    let trustSkillAlways: String?
}

/// Shared across tabs so choosing another part of the app never hides an approval.
/// All confirmations render inline in the chat stream instead of modal system
/// alerts; when the user is on another tab, a non-blocking top banner links back.
struct ApprovalSheet: ViewModifier {
    let isOnChatTab: Bool
    let onGoToChat: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(SkillScriptTrustStore.self) private var scriptTrust
    @State private var pending: PendingApproval?
    @State private var resolver: CheckedContinuation<Bool, Never>?
    /// Card id of the handoff or inline approval currently waiting in the transcript.
    @State private var handoffCardID: UUID?
    @State private var approvalCardID: UUID?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let pending, !isOnChatTab {
                    Button(action: onGoToChat) {
                        HStack(spacing: 8) {
                            Image(systemName: "hand.raised.circle.fill")
                                .foregroundStyle(.teal)
                            Text("待确认：\(shortTitle(for: pending))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("去处理")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.teal)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.teal.opacity(0.25), lineWidth: 1))
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("pending-approval-banner")
                }
            }
            .animation(.easeInOut(duration: 0.2), value: pending?.requestID)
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
            // Tapping a desktop (or cancel) on the inline handoff card resolves the pending approval.
            .onReceive(NotificationCenter.default.publisher(for: .crabHandoffPicked)) { note in
                guard let pending, pending.toolName == "handoff_to_desktop" else { return }
                if let id = note.object as? UUID {
                    DesktopHandoffChoice.set(id)
                    finish(pending.requestID, true)
                } else {
                    finish(pending.requestID, false)
                }
            }
            // Tapping an action button on the inline approval card resolves the pending approval.
            .onReceive(NotificationCenter.default.publisher(for: .crabApprovalDecided)) { note in
                guard let decision = note.object as? InlineApprovalDecision,
                      let pending,
                      decision.requestID == pending.requestID else { return }
                if decision.approved, let skillName = decision.trustSkillAlways, !skillName.isEmpty {
                    scriptTrust.setTrusted(true, for: skillName)
                    finish(pending.requestID, true, outcome: .approvedAlways)
                } else {
                    finish(pending.requestID, decision.approved)
                }
            }
    }

    private func shortTitle(for request: PendingApproval) -> String {
        switch request.toolName {
        case "handoff_to_desktop": return "转交给电脑"
        case "create_reminder": return "添加提醒"
        case "create_calendar_event": return "添加日程"
        case "complete_system_reminder": return "完成系统提醒"
        case "create_todo": return "添加待办"
        case "complete_todo": return "标记待办完成"
        case "create_skill": return "保存技能"
        case "run_skill_script":
            if let skill = request.skillName, !skill.isEmpty {
                return "运行「\(skill)」脚本"
            }
            return "运行技能脚本"
        default: return "保存成果"
        }
    }

    private func decide(_ request: PendingApproval) async -> Bool {
        // Trusted skill scripts execute immediately without interrupting the user.
        if request.toolName == "run_skill_script",
           scriptTrust.isAutoApproved(skillName: request.skillName) {
            return true
        }
        // Handoffs render as an inline card with paired desktops.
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
        // All other L2 actions render as a unified inline card inside the chat stream.
        return await withTaskCancellationHandler {
            guard !_Concurrency.Task.isCancelled, pending == nil, request.expiresAt > .now else { return false }
            return await withCheckedContinuation { continuation in
                resolver = continuation
                pending = request
                let item = AppModel.TranscriptItem(kind: .approval(
                    requestID: request.requestID,
                    toolName: request.toolName,
                    skillName: request.skillName,
                    summary: request.summary,
                    outcome: .pending
                ))
                approvalCardID = item.id
                model.appendLiveItem(item)
            }
        } onCancel: {
            _Concurrency.Task { @MainActor in finish(request.requestID, false) }
        }
    }

    private func finish(
        _ id: String,
        _ approved: Bool,
        outcome explicitOutcome: AppModel.TranscriptItem.ApprovalOutcome? = nil
    ) {
        guard let pending, pending.requestID == id else { return }
        let decision = approved && pending.expiresAt > .now
        self.pending = nil
        if let cardID = handoffCardID {
            model.resolveHandoffCard(cardID, approved: decision)
        }
        handoffCardID = nil
        if let cardID = approvalCardID {
            let finalOutcome: AppModel.TranscriptItem.ApprovalOutcome = decision
                ? (explicitOutcome ?? .approved)
                : .declined
            model.resolveApprovalCard(cardID, outcome: finalOutcome)
        }
        approvalCardID = nil
        let continuation = resolver
        resolver = nil
        continuation?.resume(returning: decision)
    }
}

extension Notification.Name {
    /// Posted by the inline handoff card with the chosen desktop id (or nil on cancel).
    static let crabHandoffPicked = Notification.Name("crabHandoffPicked")
    /// Posted by the inline approval card with an `InlineApprovalDecision`.
    static let crabApprovalDecided = Notification.Name("crabApprovalDecided")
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
    func approvalSheet(isOnChatTab: Bool, onGoToChat: @escaping () -> Void) -> some View {
        modifier(ApprovalSheet(isOnChatTab: isOnChatTab, onGoToChat: onGoToChat))
    }
}

/// Artifacts produced in conversations (roadmap §2.3): newest first, grouped
/// by filename with version badges. Supports viewing either the active
/// conversation's artifacts or all conversations' artifacts.
struct ArtifactPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var scope: Scope = .all
    @State private var groups: [ArtifactGroup] = []
    @State private var preview: Artifact?
    @State private var previewText = ""
    @State private var shareURL: URL?
    @State private var shareError: String?

    private enum Scope: String, CaseIterable, Identifiable {
        case all = "全部对话"
        case active = "当前对话"
        var id: Self { self }
    }

    private struct ArtifactGroup: Identifiable {
        let id: String
        let filename: String
        let format: String
        let conversationTitle: String?
        let latestDate: Date
        let versions: [Artifact]
    }

    private var reloadKey: String {
        "\(scope.rawValue)-\(model.activeConversationID ?? "")-\(model.transcriptRevision)-\(model.conversationsRevision)"
    }

    var body: some View {
        List {
            Section {
                Picker("范围", selection: $scope) {
                    ForEach(Scope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if scope == .active, let title = model.activeConversation?.title, !title.isEmpty {
                Section {
                    Label("当前对话：\(title)", systemImage: "bubble.left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if groups.isEmpty {
                ContentUnavailableView(
                    "还没有成果",
                    systemImage: "doc.badge.plus",
                    description: Text(scope == .active
                        ? "当前对话还没有保存成果。可切换到「全部对话」，或让助手把内容整理保存为 Markdown / JSON。"
                        : "让助手把内容整理成 Markdown 或 JSON 保存，或生成周报存为成果，都会出现在这里。")
                )
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.versions) { artifact in
                        versionRow(artifact)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: group.filename + "." + group.format)
                        if scope == .all, let convTitle = group.conversationTitle, !convTitle.isEmpty {
                            Text("来自：\(convTitle)").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .navigationTitle("成果")
        .refreshable { await reload() }
        .task(id: reloadKey) { await reload() }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview {
                ArtifactPreview(artifact: preview, text: previewText, url: artifactURL(preview))
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL { ShareSheet(items: [url]) }
        }
        .alert("无法导出", isPresented: Binding(get: { shareError != nil }, set: { if !$0 { shareError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(shareError ?? "")
        }
    }

    private func reload() async {
        let activeID = model.activeConversationID
        let allConvs = model.activeConversations + model.archivedConversations
        let convTitleMap = Dictionary(uniqueKeysWithValues: allConvs.map { ($0.id, $0.title) })
        let currentScope = scope
        let artifacts: [Artifact] = (try? await model.work.read { state -> [Artifact] in
            if currentScope == .active {
                guard let activeID else { return [] }
                return state.artifacts.values.filter { $0.taskID.hasPrefix(activeID + ":") }
            }
            return Array(state.artifacts.values)
        }) ?? []
        var byKey: [String: (convID: String, filename: String, format: String, list: [Artifact])] = [:]
        for a in artifacts {
            let convID = a.taskID.split(separator: ":").first.map(String.init) ?? ""
            let name = a.relativePath.split(separator: "/").last.map(String.init) ?? a.id
            let stem = name.replacingOccurrences(of: ".v\(a.version).\(a.format)", with: "")
            let key = "\(convID)|\(stem).\(a.format)"
            var entry = byKey[key] ?? (convID: convID, filename: stem, format: a.format, list: [])
            entry.list.append(a)
            byKey[key] = entry
        }
        groups = byKey.map { key, entry in
            let sortedVersions = entry.list.sorted { $0.version > $1.version }
            let latest = sortedVersions.first.map(artifactVersionDate) ?? .distantPast
            return ArtifactGroup(
                id: key,
                filename: entry.filename,
                format: entry.format,
                conversationTitle: convTitleMap[entry.convID],
                latestDate: latest,
                versions: sortedVersions
            )
        }
        .sorted { $0.latestDate > $1.latestDate }
    }

    private func versionRow(_ artifact: Artifact) -> some View {
        Button { open(artifact) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "v\(artifact.version)").font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(verbatim: metaLine(artifact)).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("分享", systemImage: "square.and.arrow.up") { share(artifact) }.tint(.blue)
        }
        .contextMenu {
            Button { open(artifact) } label: { Label("预览", systemImage: "eye") }
            Button {
                let store = ArtifactStore(root: model.container.supportDirectory)
                if let content = try? store.read(artifact) {
                    UIPasteboard.general.string = content
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: { Label("复制全文", systemImage: "doc.on.doc") }
            Button { share(artifact) } label: { Label("导出或分享", systemImage: "square.and.arrow.up") }
        }
    }

    private func metaLine(_ a: Artifact) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(a.byteCount), countStyle: .file)
        let relative = Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: "zh_CN")).format(artifactVersionDate(a))
        return "\(size) · \(relative)"
    }

    private func artifactVersionDate(_ a: Artifact) -> Date {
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

    private func share(_ artifact: Artifact) {
        if let url = artifactURL(artifact) {
            shareURL = url
        } else {
            shareError = "找不到该成果的本地文件，可能已被清理。"
        }
    }
}

private struct ArtifactPreview: View {
    @Environment(\.dismiss) private var dismiss
    let artifact: Artifact
    let text: String
    let url: URL?
    @State private var copied = false

    private var cleanTitle: String {
        let raw = artifact.relativePath.split(separator: "/").last.map(String.init) ?? artifact.id
        let stem = raw.replacingOccurrences(of: ".v\(artifact.version).\(artifact.format)", with: "")
        return "\(stem).\(artifact.format) (v\(artifact.version))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if artifact.format.lowercased() == "json" {
                        Text(text)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    } else {
                        MarkdownMessageView(text: text)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(cleanTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = text
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        copied = true
                        _Concurrency.Task {
                            try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("复制全文")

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
