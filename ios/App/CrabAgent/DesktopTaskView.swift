import ActivityKit
import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// Interactive desktop task commander: live SSE progress, run timeline,
/// cancel/retry, follow-up prompt, Live Activity tracking, QuickLook and
/// desktop OfficeCLI HTML preview (upgrade design Phase 2.3 & 2.4).
struct DesktopTaskView: View {
    @Environment(AppModel.self) private var model
    let task: DesktopTask
    let desktopID: UUID?

    @State private var current: DesktopTask
    @State private var detail: DesktopTaskDetail?
    @State private var artifacts: [DesktopArtifact] = []
    @State private var loading = true
    @State private var acting = false
    @State private var error: String?
    @State private var exporting: DesktopArtifact?
    @State private var exportURL: URL?
    @State private var quickLookURL: URL?
    @State private var officePreview: OfficePreviewItem?
    @State private var liveText = ""
    @State private var liveStep = ""
    @State private var followUpDraft = ""
    @State private var sendingFollowUp = false
    @State private var showAllEvents = false

    private var hasActions: Bool {
        current.isOpen || ["failed", "partial", "cancelled"].contains(current.status)
    }

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }
    private var desktopName: String {
        desktopID.flatMap { id in model.desktops.desktops.first { $0.id == id }?.name }
            ?? model.desktops.active?.name ?? "Mac"
    }

    init(task: DesktopTask, desktopID: UUID? = nil) {
        self.task = task
        self.desktopID = desktopID
        _current = State(initialValue: task)
    }

    var body: some View {
        List {
            summarySection
            if !liveStep.isEmpty || !liveText.isEmpty { liveSection }
            if hasActions { actionsSection }
            if let detail, !detail.events.isEmpty { timelineSection(detail.events) }
            artifactsSection
            if let sessionID = current.sourceSession, !sessionID.isEmpty {
                followUpSection(sessionID: sessionID)
            }
        }
        .navigationTitle("任务 #\(current.id)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await load() }
        .task(id: current.sourceSession) { await subscribeLiveIfOpen() }
        .refreshable { await load() }
        .sheet(item: Binding(get: { exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { item in
            ShareLink(item: item.url)
        }
        .sheet(item: Binding(get: { quickLookURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { quickLookURL = nil } })) { item in
            QuickLookPreview(url: item.url)
        }
        .sheet(item: $officePreview) { item in
            OfficePreviewSheet(title: item.title, html: item.html)
        }
    }

    private struct ShareItem: Identifiable { let id = UUID(); let url: URL }
    private struct OfficePreviewItem: Identifiable { let id = UUID(); let title: String; let html: String }

    private var summarySection: some View {
        Section {
            Text(current.title).font(.headline)
            HStack {
                Text(current.label).foregroundStyle(current.isOpen ? Color.accentColor : Color.secondary)
                if let owner = current.ownerName, !owner.isEmpty, owner != "main" {
                    Text("· \(owner)").foregroundStyle(.teal)
                }
                Spacer()
                if current.source == "mobile" { Text("来自手机").foregroundStyle(.secondary) }
            }.font(.caption)
            if let ws = current.workspace, !ws.isEmpty {
                Text(ws).font(.caption2).foregroundStyle(.secondary)
            }
            if let summary = current.resultSummary, !summary.isEmpty {
                MarkdownMessageView(text: summary)
            }
            if let warning = current.warningSummary, !warning.isEmpty {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                    .accessibilityIdentifier("desktop-task-warning")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
            }
        }
    }

    private var liveSection: some View {
        Section("实时进度") {
            if !liveStep.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(liveStep).font(.footnote).foregroundStyle(.teal)
                }
            }
            if !liveText.isEmpty {
                MarkdownMessageView(text: liveText)
            }
        }
    }

    private var actionsSection: some View {
        Section("控制") {
            if current.isOpen {
                Button(role: .destructive) {
                    _Concurrency.Task { await cancelTask() }
                } label: {
                    Label(acting ? "正在取消…" : "停止任务", systemImage: "stop.circle")
                }
                .disabled(acting)

                if ActivityAuthorizationInfo().areActivitiesEnabled {
                    Button {
                        startOrUpdateLiveActivity(step: liveStep.isEmpty ? current.label : liveStep)
                    } label: {
                        Label("在灵动岛 / 锁屏跟踪进度", systemImage: "rectangle.badge.checkmark")
                    }
                }
            } else if ["failed", "partial", "cancelled"].contains(current.status) {
                Button {
                    _Concurrency.Task { await retryTask() }
                } label: {
                    Label(acting ? "正在重试…" : "重试任务", systemImage: "arrow.clockwise")
                }
                .disabled(acting)
            }
        }
    }

    private func timelineSection(_ events: [DesktopTaskEvent]) -> some View {
        let visible = showAllEvents ? events : Array(events.suffix(8))
        return Section("运行记录（\(events.count)）") {
            if events.count > 8 {
                Button(showAllEvents ? "收起较早记录" : "展开全部 \(events.count) 条记录") {
                    withAnimation(.easeInOut(duration: 0.18)) { showAllEvents.toggle() }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.teal)
            }
            ForEach(visible) { ev in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(Self.eventTint(ev.eventType))
                        .frame(width: 7, height: 7)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.eventLabel(ev.eventType))
                            .font(.caption.weight(.semibold))
                        if let s = ev.summary, !s.isEmpty {
                            Text(s)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(showAllEvents ? 6 : 3)
                        }
                    }
                }
            }
        }
    }

    private static func eventLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "created", "task_created": return "任务已创建"
        case "started", "task_started", "running": return "开始执行"
        case "turn_started", "turn_start": return "新一轮推理"
        case "tool_call", "tool_started": return "调用工具"
        case "tool_result", "tool_done": return "工具返回"
        case "sub_agent_start", "subagent_start": return "派发子任务"
        case "sub_agent_end", "subagent_end": return "子任务完成"
        case "waiting_user", "approval_requested", "confirmation_requested": return "等待用户确认"
        case "approved", "confirmation_approved": return "用户已批准"
        case "rejected", "confirmation_rejected": return "用户已拒绝"
        case "artifact_created", "artifact": return "生成产出文件"
        case "done", "task_done", "completed": return "任务完成"
        case "partial": return "部分完成"
        case "failed", "task_failed", "error": return "执行失败"
        case "cancelled", "task_cancelled": return "已取消"
        case "retried", "retry": return "重新执行"
        default: return raw
        }
    }

    private static func eventTint(_ raw: String) -> Color {
        switch raw.lowercased() {
        case "done", "task_done", "completed", "approved", "confirmation_approved": return .green
        case "failed", "task_failed", "error", "rejected", "confirmation_rejected": return .orange
        case "waiting_user", "approval_requested", "confirmation_requested": return .yellow
        case "tool_call", "tool_started", "sub_agent_start", "subagent_start": return .teal
        default: return .secondary
        }
    }

    private var artifactsSection: some View {
        Section("成果") {
            if loading { ProgressView() }
            else if artifacts.isEmpty { Text("还没有产出文件").foregroundStyle(.secondary).font(.footnote) }
            ForEach(artifacts) { artifact in
                HStack(spacing: 10) {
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
                        if isOfficeFile(artifact.fileName) {
                            Button {
                                _Concurrency.Task { await previewOffice(artifact) }
                            } label: { Image(systemName: "doc.richtext") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("预览 Office 文档")
                        } else {
                            Button {
                                _Concurrency.Task { await downloadAndPreview(artifact) }
                            } label: { Image(systemName: "eye") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("预览 \(artifact.fileName)")
                        }
                        Button { _Concurrency.Task { await export(artifact) } } label: { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("导出 \(artifact.fileName)")
                    }
                }
            }
        }
    }

    private func followUpSection(sessionID: String) -> some View {
        Section("继续追问") {
            NavigationLink {
                DesktopSessionView(
                    session: link.sessions.first(where: { $0.sessionID == sessionID })
                        ?? DesktopSessionSummary(
                            sessionID: sessionID,
                            title: current.title,
                            workspace: current.workspace,
                            model: nil,
                            provider: nil,
                            agent: current.ownerName,
                            updatedAt: current.updatedAt
                        ),
                    desktopID: desktopID
                )
            } label: {
                Label("进入完整会话（可切换模型 / Agent）", systemImage: "bubble.left.and.bubble.right")
                    .foregroundStyle(.teal)
            }

            HStack(spacing: 8) {
                TextField("补充要求或追问桌面 Agent…", text: $followUpDraft, axis: .vertical).lineLimit(1...4)
                Button {
                    _Concurrency.Task { await sendFollowUp(sessionID: sessionID) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title3)
                }
                .disabled(sendingFollowUp || followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Logic

    private func isOfficeFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["docx", "xlsx", "pptx"].contains(ext)
    }

    private func load() async {
        do {
            if let d = try? await link.taskDetail(id: task.id) {
                detail = d
                current = d.task
                artifacts = d.artifacts
            } else {
                if let fresh = try? await link.task(id: task.id) { current = fresh }
                artifacts = try await link.artifacts(taskID: task.id)
            }
            error = nil
            if !current.isOpen { endLiveActivity(finalStatus: current.status, summary: current.resultSummary ?? current.label) }
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func subscribeLiveIfOpen() async {
        guard current.isOpen, let sessionID = current.sourceSession, !sessionID.isEmpty,
              let stream = link.eventStream(sessionID: sessionID) else { return }
        do {
            for try await event in stream {
                switch event {
                case .textDelta(let s): liveText += s
                case .toolCall(_, let name, _):
                    liveStep = "正在执行：\(name)"
                    startOrUpdateLiveActivity(step: liveStep)
                case .subAgentStart(_, _, let display, _):
                    liveStep = "子 Agent：\(display)"
                    startOrUpdateLiveActivity(step: liveStep)
                case .confirmRequest(_, let title, _, _):
                    liveStep = "等待你审批：\(title)"
                    startOrUpdateLiveActivity(step: liveStep, pendingApprovals: 1)
                case .taskUpdated(let tid, let status, let summary) where tid == current.id:
                    liveStep = status
                    if !["pending", "in_progress", "waiting_user"].contains(status) {
                        endLiveActivity(finalStatus: status, summary: summary.isEmpty ? status : summary)
                        await load()
                        return
                    }
                case .turnDone:
                    liveStep = ""
                    await load()
                case .error(let msg):
                    error = msg
                default:
                    break
                }
            }
        } catch {
            // Stream ends naturally when leaving view or desktop disconnects.
        }
    }

    private func cancelTask() async {
        acting = true
        defer { acting = false }
        do {
            current = try await link.cancelTask(id: current.id)
            endLiveActivity(finalStatus: "cancelled", summary: "已取消")
            await load()
        } catch let e as DesktopLinkError { error = e.message }
        catch { self.error = error.localizedDescription }
    }

    private func retryTask() async {
        acting = true
        defer { acting = false }
        do {
            current = try await link.retryTask(id: current.id)
            await load()
        } catch let e as DesktopLinkError { error = e.message }
        catch { self.error = error.localizedDescription }
    }

    private func sendFollowUp(sessionID: String) async {
        let text = followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        followUpDraft = ""
        sendingFollowUp = true
        defer { sendingFollowUp = false }
        do {
            try await link.sendPrompt(sessionID: sessionID, message: text, agentName: current.ownerName)
            liveStep = "已发送追问，等待桌面响应…"
        } catch let e as DesktopLinkError {
            error = e.message
            followUpDraft = text
        } catch {
            self.error = error.localizedDescription
            followUpDraft = text
        }
    }

    private func downloadTemp(_ artifact: DesktopArtifact) async throws -> URL {
        let data = try await link.download(artifact: artifact)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(artifact.fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func export(_ artifact: DesktopArtifact) async {
        exporting = artifact
        defer { exporting = nil }
        do { exportURL = try await downloadTemp(artifact) }
        catch let e as DesktopLinkError { error = e.message }
        catch { self.error = error.localizedDescription }
    }

    private func downloadAndPreview(_ artifact: DesktopArtifact) async {
        exporting = artifact
        defer { exporting = nil }
        do { quickLookURL = try await downloadTemp(artifact) }
        catch let e as DesktopLinkError { error = e.message }
        catch { self.error = error.localizedDescription }
    }

    private func previewOffice(_ artifact: DesktopArtifact) async {
        exporting = artifact
        defer { exporting = nil }
        do {
            let html = try await link.officePreviewHTML(path: artifact.path)
            officePreview = OfficePreviewItem(title: artifact.fileName, html: html)
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func startOrUpdateLiveActivity(step: String, pendingApprovals: Int = 0) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = DesktopTaskActivityAttributes.ContentState(
            status: pendingApprovals > 0 ? "waiting_user" : current.status,
            stepSummary: step,
            pendingApprovals: pendingApprovals,
            updatedAt: .now
        )
        let taskID = current.id
        let name = desktopName
        let title = current.title
        _Concurrency.Task.detached {
            await Self.applyLiveActivityUpdate(taskID: taskID, desktopName: name, title: title, state: state)
        }
    }

    private func endLiveActivity(finalStatus: String, summary: String) {
        let state = DesktopTaskActivityAttributes.ContentState(
            status: finalStatus, stepSummary: summary, pendingApprovals: 0, updatedAt: .now
        )
        let taskID = current.id
        _Concurrency.Task.detached {
            await Self.applyLiveActivityEnd(taskID: taskID, state: state)
        }
    }

    private nonisolated static func applyLiveActivityUpdate(
        taskID: Int, desktopName: String, title: String, state: DesktopTaskActivityAttributes.ContentState
    ) async {
        if let existing = Activity<DesktopTaskActivityAttributes>.activities.first(where: { $0.attributes.taskID == taskID }) {
            await existing.update(ActivityContent(state: state, staleDate: nil))
        } else {
            let attrs = DesktopTaskActivityAttributes(desktopName: desktopName, taskID: taskID, taskTitle: title)
            _ = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))
        }
    }

    private nonisolated static func applyLiveActivityEnd(
        taskID: Int, state: DesktopTaskActivityAttributes.ContentState
    ) async {
        for activity in Activity<DesktopTaskActivityAttributes>.activities where activity.attributes.taskID == taskID {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(.now.addingTimeInterval(300)))
        }
    }
}
