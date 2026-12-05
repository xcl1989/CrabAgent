import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// "桌面" tab: the Mac executes, the phone follows and decides.
/// Everything here degrades to a clear message when the Mac is off the tailnet.
struct DesktopView: View {
    @Environment(AppModel.self) private var model
    @Binding var pendingNavigation: DesktopLinkInbox.Pending?
    @State private var showPairing = false
    @State private var showNewHandoff = false
    @State private var detailTarget: DetailTarget?
    @State private var confirmTarget: ConfirmTarget?
    @State private var sessionTarget: SessionTarget?
    @State private var deepLinkNotice: String?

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
                        Button { showPairing = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("添加电脑")
                    }
                }
            }
            .sheet(isPresented: $showPairing) {
                PairingView()
                    .onDisappear { _Concurrency.Task { await link.probe(); await link.refresh() } }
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
            desktopsSection
            statusSection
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
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote) }
            }
            requestsSection
            tasksSection
            if !link.sessions.isEmpty { sessionsSection }
            Section {
                Button(role: .destructive) {
                    if let activeID = model.desktops.activeID {
                        model.desktops.remove(activeID)
                    }
                    if !model.desktops.hasDesktop { model.desktop.unpair() }
                } label: { Text("移除这台电脑") }
                    .disabled(!isPaired)
            } footer: {
                Text("工作区：\(link.config?.defaultWorkspace.isEmpty == false ? link.config!.defaultWorkspace : "未设置")")
            }
        }
    }

    /// Every paired desktop. Tap to make it the active one (what the "桌面"
    /// tab and notifications default to); swipe to remove.
    private var desktopsSection: some View {
        Section {
            ForEach(model.desktops.desktops) { desktop in
                Button {
                    model.desktops.setActive(desktop.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(desktop.name).foregroundStyle(.primary)
                            Text(desktop.link.serverURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if desktop.id == model.desktops.activeID {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                        }
                    }
                }
            }
            .onDelete { indexSet in
                for index in indexSet { model.desktops.remove(model.desktops.desktops[index].id) }
                if !model.desktops.hasDesktop { model.desktop.unpair() }
            }
        } header: { Text("已连接的电脑") } footer: {
            Text("在对话里让助手做事，它判断需要电脑时会问你要交给哪台。这里只管理连接。")
        }
    }

    private var statusSection: some View {
        Section {
            HStack {
                reachabilityDot
                Text(statusText)
                Spacer()
                if link.isRefreshing { ProgressView() }
            }
            .font(.subheadline)
        }
    }

    private var reachabilityDot: some View {
        Circle().fill(color).frame(width: 10, height: 10)
    }

    private var color: Color {
        switch link.reachability {
        case .reachable: return .green
        case .checking: return .gray
        case .unreachable: return .orange
        }
    }

    private var statusText: String {
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上 Mac（\(why)）— 请确认在同一 Wi-Fi 或已连 Tailscale"
        }
    }

    // MARK: Requests

    private var requestsSection: some View {
        Section {
            if link.requests.isEmpty {
                Text("没有等你处理的事").foregroundStyle(.secondary).font(.footnote)
            }
            ForEach(link.requests) { request in
                Button { confirmTarget = ConfirmTarget(desktopID: activeDesktopID, request: request) } label: { RequestRow(request: request) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("desktop-request-\(request.requestKey)")
            }
        } header: { Text("等你处理") }
    }

    // MARK: Tasks

    private var tasksSection: some View {
        Section {
            if link.tasks.isEmpty {
                Text("还没有任务").foregroundStyle(.secondary).font(.footnote)
            }
            ForEach(openTasks) { task in TaskRow(task: task) { detailTarget = DetailTarget(desktopID: activeDesktopID, task: task) } }
            if !doneTasks.isEmpty {
                DisclosureGroup("已完成（\(doneTasks.count)）") {
                    ForEach(doneTasks) { task in TaskRow(task: task) { detailTarget = DetailTarget(desktopID: activeDesktopID, task: task) } }
                }
            }
        } header: { Text("任务") }
    }

    private var sessionsSection: some View {
        Section("桌面最近会话") {
            ForEach(link.sessions.prefix(6)) { session in
                Button {
                    sessionTarget = SessionTarget(desktopID: activeDesktopID, session: session)
                } label: {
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
                }
            }
        }
    }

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

    private var openTasks: [DesktopTask] { link.tasks.filter(\.isOpen) }
    private var doneTasks: [DesktopTask] { link.tasks.filter { !$0.isOpen } }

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
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.body).lineLimit(2).foregroundStyle(.primary)
                HStack(spacing: 8) {
                    Text(task.label).font(.caption).foregroundStyle(task.isOpen ? Color.accentColor : Color.secondary)
                    if task.source == "mobile" {
                        Text("来自手机").font(.caption2).foregroundStyle(.secondary)
                    }
                }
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
