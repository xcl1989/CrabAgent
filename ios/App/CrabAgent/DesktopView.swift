import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// "桌面" tab: compact connection header, urgent approvals on top (only when
/// present), and a clean segmented switch between desktop Tasks and Sessions.
struct DesktopView: View {
    @Environment(AppModel.self) private var model
    @Binding var pendingNavigation: DesktopLinkInbox.Pending?
    @Binding var pendingPair: DesktopLinkInbox.Pair?
    @State private var showPairing = false
    @State private var activePairSeed: DesktopLinkInbox.Pair?
    @State private var showNewHandoff = false
    @State private var detailTarget: DetailTarget?
    @State private var confirmTarget: ConfirmTarget?
    @State private var sessionTarget: SessionTarget?
    @State private var deepLinkNotice: String?
    @State private var segment: Segment = .tasks
    @State private var showAllDoneTasks = false

    private enum Segment: String, CaseIterable, Identifiable {
        case tasks, sessions
        var id: Self { self }
    }

    private struct SessionTarget: Identifiable {
        let desktopID: UUID?
        let session: DesktopSessionSummary
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(session.sessionID)" }
    }

    private struct DetailTarget: Identifiable {
        let desktopID: UUID?
        let task: DesktopTask
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(task.id)" }
    }

    private struct ConfirmTarget: Identifiable {
        let desktopID: UUID?
        let request: DesktopRequest
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(request.requestKey)" }
    }

    private var activeDesktopID: UUID? { model.desktops.activeID }
    private var activeDesktop: PairedDesktop? { model.desktops.active }
    private var link: DesktopLink { model.desktops.activeLink ?? model.desktop }
    private var isPaired: Bool { model.desktops.hasDesktop || model.desktop.isPaired }

    var body: some View {
        NavigationStack {
            Group {
                if !isPaired {
                    unpaired
                } else {
                    paired
                }
            }
            .navigationTitle("桌面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isPaired {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { showNewHandoff = true } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("交给 Mac 新任务")
                        Menu {
                            if model.desktops.desktops.count > 1 {
                                Section("切换电脑") {
                                    ForEach(model.desktops.desktops) { desktop in
                                        Button {
                                            model.desktops.setActive(desktop.id)
                                        } label: {
                                            if desktop.id == model.desktops.activeID {
                                                Label(desktop.name, systemImage: "checkmark")
                                            } else {
                                                Text(desktop.name)
                                            }
                                        }
                                    }
                                }
                            }
                            Button {
                                _Concurrency.Task { await link.probe(); await link.refresh() }
                            } label: {
                                Label("刷新状态", systemImage: "arrow.clockwise")
                            }
                            Button {
                                showPairing = true
                            } label: {
                                Label("连接新电脑", systemImage: "qrcode.viewfinder")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多桌面操作")
                    }
                }
            }
            .sheet(isPresented: $showPairing, onDismiss: { activePairSeed = nil }) {
                PairingView(
                    initialCode: activePairSeed?.code,
                    initialServers: activePairSeed?.servers ?? []
                )
                .onDisappear { _Concurrency.Task { await link.probe(); await link.refresh() } }
            }
            .onChange(of: pendingPair, initial: true) { _, pair in
                guard let pair else { return }
                pendingPair = nil
                activePairSeed = pair
                showPairing = true
            }
            .sheet(isPresented: $showNewHandoff) {
                DesktopHandoffSheet(desktopID: activeDesktopID) { _ in
                    _Concurrency.Task { await link.refresh() }
                }
            }
            .sheet(item: $detailTarget) { target in
                DesktopTaskView(task: target.task, desktopID: target.desktopID)
            }
            .sheet(item: $sessionTarget) { target in
                DesktopSessionView(session: target.session, desktopID: target.desktopID)
            }
            .sheet(item: $confirmTarget) { target in
                RequestDecisionSheet(request: target.request) { decision, answer in
                    _Concurrency.Task { await decide(target.request, desktopID: target.desktopID, decision: decision, answer: answer) }
                }
            }
            .task(id: activeDesktopID) {
                guard isPaired else { return }
                await link.probe()
                await link.refresh()
                await handlePendingNavigationIfNeeded()
                await subscribeGlobalSSE()
            }
            .task(id: pendingNavigation?.token) {
                await handlePendingNavigationIfNeeded()
            }
            .refreshable { await link.probe(); await link.refresh() }
        }
    }

    // MARK: Unpaired

    private var unpaired: some View {
        ContentUnavailableView(
            "还没有连接 Mac",
            systemImage: "desktopcomputer",
            description: Text("扫码配对后，可以把事情交给 Mac 处理，在手机上跟进进度、审批、取回成果。手机和 Mac 需在同一 Wi-Fi，或通过 Tailscale 连接。")
        )
        .overlay(alignment: .bottom) {
            Button {
                showPairing = true
            } label: {
                Label("扫码连接", systemImage: "qrcode.viewfinder").frame(maxWidth: 280)
            }
            .buttonStyle(.borderedProminent).padding(.bottom, 24)
        }
    }

    // MARK: Paired

    private var paired: some View {
        List {
            headerSection

            if let notice = deepLinkNotice {
                Section {
                    HStack {
                        Label(notice, systemImage: "info.circle").foregroundStyle(.teal).font(.footnote)
                        Spacer()
                        Button("知道了") { deepLinkNotice = nil }.font(.caption)
                    }
                }
            }

            if let error = link.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.footnote)
                }
            }

            if !link.requests.isEmpty {
                requestsSection
            }

            Section {
                Picker("视图", selection: $segment) {
                    Text(runningTasks.isEmpty ? "任务" : "任务 (\(runningTasks.count))").tag(Segment.tasks)
                    Text(link.sessions.isEmpty ? "会话" : "会话 (\(link.sessions.count))").tag(Segment.sessions)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            switch segment {
            case .tasks:
                tasksContent
            case .sessions:
                sessionsContent
            }
        }
    }

    /// Single compact status strip: active Mac name + live online/offline dot.
    private var headerSection: some View {
        Section {
            HStack(spacing: 10) {
                Circle().fill(statusColor).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeDesktop?.name ?? link.config?.serverURL.host ?? "Mac")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusTextColor)
                        .lineLimit(2)
                }
                Spacer()
                if link.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if model.desktops.desktops.count > 1 {
                    Menu {
                        ForEach(model.desktops.desktops) { desktop in
                            Button {
                                model.desktops.setActive(desktop.id)
                            } label: {
                                if desktop.id == model.desktops.activeID {
                                    Label(desktop.name, systemImage: "checkmark")
                                } else {
                                    Text(desktop.name)
                                }
                            }
                        }
                    } label: {
                        Text("切换")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                            .foregroundStyle(.teal)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var statusColor: Color {
        switch link.reachability {
        case .reachable: return .green
        case .checking: return .gray
        case .unreachable: return .orange
        }
    }

    private var statusTextColor: Color {
        switch link.reachability {
        case .reachable: return .secondary
        case .checking: return .secondary
        case .unreachable: return .orange
        }
    }

    private var statusText: String {
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上 Mac（\(why)）"
        }
    }

    // MARK: Urgent Approvals

    private var requestsSection: some View {
        Section {
            ForEach(link.requests) { request in
                Button { confirmTarget = ConfirmTarget(desktopID: activeDesktopID, request: request) } label: {
                    RequestRow(request: request)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("desktop-request-\(request.requestKey)")
            }
        } header: {
            HStack(spacing: 6) {
                Text("等你处理")
                Text("\(link.requests.count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: Tasks

    @ViewBuilder
    private var tasksContent: some View {
        if desktopTasks.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("暂无桌面任务", systemImage: "checklist")
                } description: {
                    Text("点右上角新建，或在「助手」对话里直接让 Mac 帮你处理电脑上的事。")
                } actions: {
                    Button("交给 Mac 新任务") { showNewHandoff = true }
                        .buttonStyle(.bordered)
                }
            }
        } else {
            if !runningTasks.isEmpty {
                Section("进行中") {
                    ForEach(runningTasks) { task in
                        TaskRow(task: task) { detailTarget = DetailTarget(desktopID: activeDesktopID, task: task) }
                    }
                }
            }

            if !recentTasks.isEmpty {
                let visibleDone = showAllDoneTasks ? recentTasks : Array(recentTasks.prefix(5))
                Section("最近任务") {
                    ForEach(visibleDone) { task in
                        TaskRow(task: task) { detailTarget = DetailTarget(desktopID: activeDesktopID, task: task) }
                    }
                    if recentTasks.count > 5 {
                        Button(showAllDoneTasks ? "收起" : "查看全部 \(recentTasks.count) 条") {
                            showAllDoneTasks.toggle()
                        }
                        .font(.footnote)
                        .foregroundStyle(.teal)
                    }
                }
            }
        }
    }

    // MARK: Sessions

    @ViewBuilder
    private var sessionsContent: some View {
        if link.sessions.isEmpty {
            Section {
                ContentUnavailableView(
                    "暂无桌面会话",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Mac 端的近期对话会显示在这里，点开即可继续聊。")
                )
            }
        } else {
            Section {
                ForEach(link.sessions.prefix(12)) { session in
                    Button {
                        sessionTarget = SessionTarget(desktopID: activeDesktopID, session: session)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.title.isEmpty ? "未命名会话" : session.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let ws = session.workspace, !ws.isEmpty {
                                    Text((ws as NSString).lastPathComponent)
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    // MARK: SSE & Actions

    private func subscribeGlobalSSE() async {
        guard let stream = link.eventStream(sessionID: nil) else { return }
        do {
            for try await event in stream {
                switch event {
                case .taskUpdated, .confirmRequest, .inputRequest:
                    await link.refresh()
                default:
                    break
                }
            }
        } catch {
            // Non-fatal: pull-to-refresh or foreground revisit restores state.
        }
    }

    /// Excludes email-extracted background reminders (`source == "email"`) so
    /// the Desktop tab only shows real desktop agent execution tasks.
    private var desktopTasks: [DesktopTask] { link.tasks.filter { $0.source != "email" } }
    private var runningTasks: [DesktopTask] { desktopTasks.filter(\.isActive) }
    private var recentTasks: [DesktopTask] { desktopTasks.filter { !$0.isActive } }

    private func decide(_ request: DesktopRequest, desktopID: UUID?, decision: DesktopLink.Decision, answer: String) async {
        let targetLink = desktopID.flatMap { model.desktops.link(for: $0) } ?? link
        do {
            try await targetLink.decide(request, decision: decision, answer: answer)
            await targetLink.refresh()
        } catch let e as DesktopLinkError {
            model.lastError = e.message
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func handlePendingNavigationIfNeeded() async {
        guard let pending = pendingNavigation, isPaired else { return }
        pendingNavigation = nil
        if let host = pending.desktopHost, let matched = model.desktops.desktop(matchingHost: host) {
            model.desktops.setActive(matched.id)
        }
        let targetDesktopID = model.desktops.activeID
        let targetLink = targetDesktopID.flatMap { model.desktops.link(for: $0) } ?? link
        await targetLink.refresh()
        if let key = pending.requestKey, !key.isEmpty {
            if let req = targetLink.requests.first(where: { $0.requestKey == key }) {
                confirmTarget = ConfirmTarget(desktopID: targetDesktopID, request: req)
                deepLinkNotice = nil
                return
            } else {
                deepLinkNotice = "这条审批请求已在其他端处理或已过期。"
            }
        }
        if let taskID = pending.taskID {
            segment = .tasks
            if let existing = targetLink.tasks.first(where: { $0.id == taskID }) {
                detailTarget = DetailTarget(desktopID: targetDesktopID, task: existing)
                return
            }
            if let fetched = try? await targetLink.task(id: taskID) {
                detailTarget = DetailTarget(desktopID: targetDesktopID, task: fetched)
                return
            }
            deepLinkNotice = "找不到任务 #\(taskID)（可能已被删除或桌面离线）。"
        }
    }
}

// MARK: - Rows

private struct RequestRow: View {
    let request: DesktopRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(request.kindLabel).font(.caption.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((request.isHighRisk ? Color.red : Color.accentColor).opacity(0.15), in: Capsule())
                if request.isHighRisk {
                    Text("高风险").font(.caption.weight(.semibold)).foregroundStyle(.red)
                }
            }
            Text(request.title).font(.body).lineLimit(2)
            if let taskID = request.taskID {
                Text("任务 #\(taskID)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct TaskRow: View {
    let task: DesktopTask
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                    HStack(spacing: 8) {
                        Text(task.label).font(.caption).foregroundStyle(task.isActive ? Color.accentColor : Color.secondary)
                        if task.source == "mobile" {
                            Text("来自手机").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .accessibilityIdentifier("desktop-task-\(task.id)")
    }
}

// MARK: - Decision sheet

/// High-risk requests require a second explicit tap. Nothing is approved by
/// opening the sheet.
struct RequestDecisionSheet: View {
    let request: DesktopRequest
    let onDecide: (DesktopLink.Decision, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var answer = ""
    @State private var confirmHighRisk = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 6) {
                        Text(request.kindLabel).font(.caption.weight(.semibold))
                        if request.isHighRisk {
                            Text("高风险").font(.caption.weight(.semibold)).foregroundStyle(.red)
                        }
                    }
                    Text(request.title).font(.headline)
                    if let description = request.description, !description.isEmpty {
                        Text(description).font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    if let question = request.question, !question.isEmpty {
                        Text(question).font(.body)
                    }
                }
                if let options = request.options, !options.isEmpty {
                    Section("选项") {
                        ForEach(options) { option in
                            Button {
                                submit(.approve, option.id)
                            } label: { Text(option.label).frame(maxWidth: .infinity, alignment: .leading) }
                                .disabled(working)
                        }
                    }
                } else if request.requestType == "input" {
                    Section("你的回答") {
                        TextField("输入回答", text: $answer, axis: .vertical).lineLimit(2...6)
                        Button("提交回答") { submit(.answer, answer) }
                            .disabled(working || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if request.requestType == "approval" {
                    Section {
                        if request.isHighRisk {
                            if !confirmHighRisk {
                                Button("这是高风险操作，我要再看一次") { confirmHighRisk = true }
                                    .foregroundStyle(.red)
                            } else {
                                Button(role: .destructive) { submit(.approve, "") } label: { Text("确认批准高风险操作") }
                            }
                        } else {
                            Button("批准") { submit(.approve, "") }
                        }
                        Button("拒绝", role: .cancel) { submit(.reject, "") }
                    } footer: {
                        Text("批准后桌面会立即继续执行；拒绝会把决定交还给 Agent。")
                    }
                }
            }
            .navigationTitle("处理请求")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(working) } }
        }
    }

    private func submit(_ decision: DesktopLink.Decision, _ value: String) {
        working = true
        onDecide(decision, value)
        dismiss()
    }
}

// MARK: - Handoff composer

struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(_ onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}
