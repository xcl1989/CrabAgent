import ActivityKit
import AgentCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Interactive desktop task commander: live SSE progress, inline approvals,
/// run timeline, cancel/retry, follow-up prompt, Live Activity tracking,
/// QuickLook, native Share Sheet, and desktop OfficeCLI HTML preview.
struct DesktopTaskView: View {
    @Environment(AppModel.self) private var model
    let task: DesktopTask
    let desktopID: UUID?

    @State private var current: DesktopTask
    @State private var detail: DesktopTaskDetail?
    @State private var artifacts: [DesktopArtifact] = []
    @State private var pendingRequests: [DesktopRequest] = []
    @State private var activeRequest: DesktopRequest?
    @State private var loading = true
    @State private var acting = false
    @State private var confirmingCancel = false
    @State private var error: String?
    @State private var exporting: DesktopArtifact?
    @State private var exportURL: URL?
    @State private var quickLookURL: URL?
    @State private var officePreview: OfficePreviewItem?
    @State private var liveText = ""
    @State private var liveStep = ""
    @State private var liveTrigger = 0
    @State private var followUpDraft = ""
    @State private var sendingFollowUp = false
    @State private var showAllEvents = false
    @State private var trackingLiveActivity = false
    @State private var liveActivityNotice: String?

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
    private var desktopHost: String? {
        link.config?.serverURL.host
    }

    private var sseTaskKey: String {
        "\(current.sourceSession ?? "")-\(current.isOpen)-\(liveTrigger)"
    }

    init(task: DesktopTask, desktopID: UUID? = nil) {
        self.task = task
        self.desktopID = desktopID
        _current = State(initialValue: task)
    }

    var body: some View {
        List {
            summarySection
            if !pendingRequests.isEmpty { pendingRequestsSection }
            if !liveStep.isEmpty || !liveText.isEmpty { liveSection }
            if hasActions { actionsSection }
            if let detail, !detail.events.isEmpty { timelineSection(detail.events) }
            artifactsSection
            if let sessionID = current.sourceSession, !sessionID.isEmpty {
                followUpSection(sessionID: sessionID)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("任务 #\(current.id)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            refreshLiveActivityStatus()
            await load()
        }
        .task(id: sseTaskKey) { await subscribeLiveIfOpen() }
        .refreshable { await load() }
        .sheet(item: Binding(get: { exportURL.map { URLSheetBox(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { item in
            ActivityShareSheet(url: item.url)
        }
        .sheet(item: Binding(get: { quickLookURL.map { URLSheetBox(url: $0) } }, set: { if $0 == nil { quickLookURL = nil } })) { item in
            QuickLookPreview(url: item.url)
        }
        .sheet(item: $officePreview) { item in
            OfficePreviewSheet(title: item.title, html: item.html)
        }
        .sheet(item: $activeRequest) { req in
            RequestDecisionSheet(request: req) { decision, answer in
                await decideRequest(req, decision: decision, answer: answer)
            }
        }
        .confirmationDialog("停止这个桌面任务？", isPresented: $confirmingCancel, titleVisibility: .visible) {
            Button("停止任务", role: .destructive) {
                _Concurrency.Task { await cancelTask() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("Mac 上的执行会被立即中止，已完成的部分成果会保留。")
        }
    }

    private struct URLSheetBox: Identifiable {
        var id: String { url.absoluteString }
        let url: URL
    }
    private struct OfficePreviewItem: Identifiable { let id = UUID(); let title: String; let html: String }

    private var pendingRequestsSection: some View {
        Section {
            ForEach(pendingRequests) { req in
                Button {
                    activeRequest = req
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: req.isHighRisk ? "exclamationmark.shield.fill" : "hand.raised.fill")
                            .foregroundStyle(req.isHighRisk ? .red : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(req.parsedDetail.actionHeadline)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("点这里审批或回复")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("等你处理（\(pendingRequests.count)）")
                .foregroundStyle(.orange)
        }
    }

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
        Section {
            if current.isOpen {
                Button(role: .destructive) {
                    confirmingCancel = true
                } label: {
                    Label(acting ? "正在取消…" : "停止任务", systemImage: "stop.circle")
                }
                .disabled(acting)

                if ActivityAuthorizationInfo().areActivitiesEnabled {
                    if trackingLiveActivity {
                        Button {
                            stopLiveActivityManually()
                        } label: {
                            Label("停止灵动岛跟踪", systemImage: "rectangle.badge.minus")
                        }
                    } else {
                        Button {
                            startLiveActivityManually()
                        } label: {
                            Label("在灵动岛 / 锁屏跟踪进度", systemImage: "rectangle.badge.checkmark")
                        }
                    }
                }
                if let liveActivityNotice {
                    Text(liveActivityNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if ["failed", "partial", "cancelled"].contains(current.status) {
                Button {
                    _Concurrency.Task { await retryTask() }
                } label: {
                    Label(acting ? "正在重试…" : "重试任务", systemImage: "arrow.clockwise")
                }
                .disabled(acting)
            }
        } header: { Text("控制") }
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
                        HStack(spacing: 6) {
                            Text(Self.eventLabel(ev.eventType))
                                .font(.caption.weight(.semibold))
                            if let time = Self.formatEventTime(ev.createdAt) {
                                Spacer()
                                Text(time)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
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

    private static func formatEventTime(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = iso.date(from: raw)
        if date == nil {
            iso.formatOptions = [.withInternetDateTime]
            date = iso.date(from: raw)
        }
        guard let date else { return nil }
        return date.formatted(Date.FormatStyle().hour().minute().second().locale(Locale(identifier: "zh_CN")))
    }

    private static func artifactStatusLabel(_ status: String) -> String {
        switch status.lowercased() {
        case "available", "ready": return "可下载"
        case "pending", "generating": return "生成中"
        case "missing", "deleted": return "已移除"
        default: return status
        }
    }

    private static func taskStatusLabel(_ status: String) -> String {
        switch status.lowercased() {
        case "pending": return "排队中"
        case "in_progress": return "执行中"
        case "waiting_user": return "等你处理"
        case "done": return "已完成"
        case "partial": return "部分完成"
        case "failed": return "执行失败"
        case "cancelled": return "已取消"
        default: return status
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
                            Text("v\(version) · \(Self.artifactStatusLabel(artifact.status))").font(.caption2).foregroundStyle(.secondary)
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
                Label("进入完整会话（可发附件 / 切换模型与 Agent）", systemImage: "bubble.left.and.bubble.right")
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
            await refreshPendingRequests()
            error = nil
            if !current.isOpen { endLiveActivity(finalStatus: current.status, summary: current.resultSummary ?? current.label) }
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func refreshPendingRequests() async {
        let fetched = (try? await link.fetchPendingRequests(sessionID: current.sourceSession)) ?? []
        pendingRequests = fetched.filter { req in
            req.taskID == current.id || (current.sourceSession != nil && req.sessionID == current.sourceSession)
        }
    }

    private func decideRequest(_ request: DesktopRequest, decision: DesktopLink.Decision, answer: String) async -> String? {
        do {
            try await link.decide(request, decision: decision, answer: answer)
            await refreshPendingRequests()
            await load()
            if pendingRequests.isEmpty && trackingLiveActivity {
                updateExistingLiveActivity(step: "已提交审批，继续执行…", pendingApprovals: 0)
            }
            return nil
        } catch let e as DesktopLinkError {
            if case .conflict = e {
                await refreshPendingRequests()
                await load()
            }
            return e.message
        } catch {
            return error.localizedDescription
        }
    }

    private func subscribeLiveIfOpen() async {
        guard (current.isOpen || liveTrigger > 0), let sessionID = current.sourceSession, !sessionID.isEmpty,
              let stream = link.eventStream(sessionID: sessionID) else { return }
        do {
            for try await event in stream {
                switch event {
                case .textDelta(let s):
                    liveText += s
                case .toolCall(_, let name, _):
                    liveStep = "正在执行：\(name)"
                    updateExistingLiveActivity(step: liveStep)
                case .subAgentStart(_, _, let display, _):
                    liveStep = "子 Agent：\(display)"
                    updateExistingLiveActivity(step: liveStep)
                case .confirmRequest(_, let title, _, _):
                    liveStep = "等待你审批：\(title)"
                    await refreshPendingRequests()
                    updateExistingLiveActivity(step: liveStep, pendingApprovals: max(1, pendingRequests.count))
                case .requestResolved:
                    await refreshPendingRequests()
                    if pendingRequests.isEmpty {
                        liveStep = "继续执行中…"
                        updateExistingLiveActivity(step: liveStep, pendingApprovals: 0)
                    }
                case .taskUpdated(let tid, let status, let summary) where tid == current.id:
                    liveStep = Self.taskStatusLabel(status)
                    if !["pending", "in_progress", "waiting_user"].contains(status) {
                        endLiveActivity(finalStatus: status, summary: summary.isEmpty ? Self.taskStatusLabel(status) : summary)
                        liveStep = ""
                        liveTrigger = 0
                        await load()
                        return
                    }
                case .turnDone:
                    liveStep = ""
                    liveTrigger = 0
                    await load()
                case .error(let msg):
                    error = msg
                    liveStep = ""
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
            liveStep = ""
            await load()
        } catch let e as DesktopLinkError { error = e.message }
        catch { self.error = error.localizedDescription }
    }

    private func retryTask() async {
        acting = true
        defer { acting = false }
        do {
            current = try await link.retryTask(id: current.id)
            liveText = ""
            liveStep = "已重新启动任务，等待桌面响应…"
            liveTrigger &+= 1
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
            liveText = ""
            liveStep = "已发送追问，等待桌面响应…"
            liveTrigger &+= 1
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

    private func refreshLiveActivityStatus() {
        let taskID = current.id
        trackingLiveActivity = Activity<DesktopTaskActivityAttributes>.activities.contains { $0.attributes.taskID == taskID }
    }

    private func startLiveActivityManually() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityNotice = "请在系统设置中允许 CrabAgent 显示实时活动。"
            return
        }
        let step = liveStep.isEmpty ? current.label : liveStep
        let state = DesktopTaskActivityAttributes.ContentState(
            status: pendingRequests.isEmpty ? current.status : "waiting_user",
            stepSummary: step,
            pendingApprovals: pendingRequests.count,
            updatedAt: .now
        )
        let taskID = current.id
        let name = desktopName
        let host = desktopHost
        let title = current.title
        _Concurrency.Task {
            let ok = await Self.applyLiveActivityUpdate(
                taskID: taskID, desktopName: name, desktopHost: host, title: title, state: state, createIfMissing: true
            )
            if ok {
                trackingLiveActivity = true
                liveActivityNotice = "已开启灵动岛跟踪（仅在 App 前台活跃时实时更新）。"
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                liveActivityNotice = "无法开启灵动岛，请检查系统「实时活动」权限。"
            }
        }
    }

    private func stopLiveActivityManually() {
        trackingLiveActivity = false
        liveActivityNotice = "已停止灵动岛跟踪。"
        endLiveActivity(finalStatus: current.status, summary: "已停止跟踪", immediate: true)
    }

    private func updateExistingLiveActivity(step: String, pendingApprovals: Int = 0) {
        guard trackingLiveActivity, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = DesktopTaskActivityAttributes.ContentState(
            status: pendingApprovals > 0 ? "waiting_user" : current.status,
            stepSummary: step,
            pendingApprovals: pendingApprovals,
            updatedAt: .now
        )
        let taskID = current.id
        let name = desktopName
        let host = desktopHost
        let title = current.title
        _Concurrency.Task.detached {
            _ = await Self.applyLiveActivityUpdate(
                taskID: taskID, desktopName: name, desktopHost: host, title: title, state: state, createIfMissing: false
            )
        }
    }

    private func endLiveActivity(finalStatus: String, summary: String, immediate: Bool = false) {
        trackingLiveActivity = false
        let state = DesktopTaskActivityAttributes.ContentState(
            status: finalStatus, stepSummary: summary, pendingApprovals: 0, updatedAt: .now
        )
        let taskID = current.id
        _Concurrency.Task.detached {
            await Self.applyLiveActivityEnd(taskID: taskID, state: state, immediate: immediate)
        }
    }

    private nonisolated static func applyLiveActivityUpdate(
        taskID: Int, desktopName: String, desktopHost: String?, title: String,
        state: DesktopTaskActivityAttributes.ContentState, createIfMissing: Bool
    ) async -> Bool {
        if let existing = Activity<DesktopTaskActivityAttributes>.activities.first(where: { $0.attributes.taskID == taskID }) {
            await existing.update(ActivityContent(state: state, staleDate: nil))
            return true
        } else if createIfMissing {
            let attrs = DesktopTaskActivityAttributes(desktopName: desktopName, desktopHost: desktopHost, taskID: taskID, taskTitle: title)
            return (try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))) != nil
        }
        return false
    }

    private nonisolated static func applyLiveActivityEnd(
        taskID: Int, state: DesktopTaskActivityAttributes.ContentState, immediate: Bool
    ) async {
        let policy: ActivityUIDismissalPolicy = immediate ? .immediate : .after(.now.addingTimeInterval(300))
        for activity in Activity<DesktopTaskActivityAttributes>.activities where activity.attributes.taskID == taskID {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: policy)
        }
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
