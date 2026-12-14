import AgentCore
import SwiftUI
import UIKit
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

    private struct SessionTarget: Identifiable, Hashable {
        let desktopID: UUID?
        let session: DesktopSessionSummary
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(session.sessionID)" }
    }

    private struct DetailTarget: Identifiable, Hashable {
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
            .navigationDestination(item: $detailTarget) { target in
                DesktopTaskView(task: target.task, desktopID: target.desktopID)
            }
            .navigationDestination(item: $sessionTarget) { target in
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
                                HStack(spacing: 6) {
                                    if let ws = session.workspace, !ws.isEmpty {
                                        Text((ws as NSString).lastPathComponent)
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    if let agent = session.agent, !agent.isEmpty, agent != "default", agent != "main" {
                                        Text(agent)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.teal)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.teal.opacity(0.12), in: Capsule())
                                    }
                                    if let modelName = session.model, !modelName.isEmpty {
                                        Text(modelName)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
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
                case .taskUpdated, .confirmRequest, .inputRequest, .requestResolved:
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
        let detail = request.parsedDetail
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(request.kindLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((request.isHighRisk ? Color.red : Color.teal).opacity(0.15), in: Capsule())
                    .foregroundStyle(request.isHighRisk ? .red : .teal)
                if request.isHighRisk {
                    Label(request.riskLabel, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
                if let badge = detail.actionBadge, !badge.isEmpty {
                    Text(badge)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let expires = request.expiresDate {
                    RequestCountdownPill(expiresAt: expires, compact: true)
                }
            }
            Text(detail.actionHeadline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            if let preview = detail.codePreview, !preview.isEmpty {
                Text(preview)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let q = request.question, !q.isEmpty {
                Text(q)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let taskID = request.taskID {
                Text("任务 #\(taskID)").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

private struct RequestCountdownPill: View {
    let expiresAt: Date
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remaining = Int(expiresAt.timeIntervalSince(ctx.date).rounded(.down))
            if remaining <= 0 {
                Text("可能已超时")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, compact ? 0 : 8)
                    .padding(.vertical, compact ? 0 : 3)
                    .background(compact ? Color.clear : Color.red.opacity(0.14), in: Capsule())
            } else {
                let urgent = remaining <= 25
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text("\(remaining)s")
                        .monospacedDigit()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(urgent ? .orange : .secondary)
                .padding(.horizontal, compact ? 0 : 8)
                .padding(.vertical, compact ? 0 : 3)
                .background(compact ? Color.clear : (urgent ? Color.orange.opacity(0.14) : Color(uiColor: .tertiarySystemFill)), in: Capsule())
            }
        }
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

/// Modern card-based approval / input / choice sheet.
/// High-risk requests require a second explicit tap; nothing is approved by opening.
struct RequestDecisionSheet: View {
    let request: DesktopRequest
    let onDecide: (DesktopLink.Decision, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var answer = ""
    @State private var confirmHighRisk = false
    @State private var working = false
    @State private var copiedPreview = false

    private var detail: DesktopRequestDetail { request.parsedDetail }

    private var accentColor: Color {
        if request.isHighRisk { return .red }
        if request.riskLevel == "medium" { return .orange }
        return .teal
    }

    private var headerIcon: String {
        switch request.requestType {
        case "approval":
            return request.isHighRisk ? "exclamationmark.shield.fill" : "checkmark.shield.fill"
        case "choice":
            return "list.bullet.circle.fill"
        case "input":
            return "text.bubble.fill"
        case "human_step":
            return "hand.raised.fill"
        default:
            return "bell.badge.fill"
        }
    }

    private var meaningfulQuestion: String? {
        guard let q = request.question?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else {
            return nil
        }
        if request.requestType == "approval", q == "是否允许执行该操作？", detail.codePreview != nil {
            return nil
        }
        return q
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard
                    if detail.targetPath != nil || detail.codePreview != nil || !detail.fields.isEmpty {
                        payloadCard
                    }
                    if let q = meaningfulQuestion {
                        questionCard(q)
                    }
                    if let options = request.options, !options.isEmpty {
                        optionsCard(options)
                    } else if request.requestType == "input" {
                        inputCard
                    }
                    if request.requestType == "approval" && confirmHighRisk {
                        highRiskBanner
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(request.kindLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(working)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if request.requestType == "approval" {
                    approvalFooter
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .animation(.easeInOut(duration: 0.18), value: confirmHighRisk)
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: headerIcon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 44, height: 44)
                    .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(detail.actionHeadline)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    if detail.actionHeadline != request.title && !request.title.isEmpty {
                        Text(request.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
            }

            // Metadata badges
            HStack(spacing: 6) {
                Text(request.riskLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.14), in: Capsule())

                if let badge = detail.actionBadge, !badge.isEmpty {
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        .lineLimit(1)
                }

                if let origin = request.originDisplayName, !origin.isEmpty {
                    Label(origin, systemImage: "cpu")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.teal.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let expires = request.expiresDate {
                    RequestCountdownPill(expiresAt: expires, compact: false)
                }
            }

            if let taskID = request.taskID {
                HStack(spacing: 4) {
                    Image(systemName: "checklist")
                    Text("关联任务 #\(taskID)")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .themeCard(inset: 14)
    }

    private var payloadCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let path = detail.targetPath, !path.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("目标路径", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if let preview = detail.codePreview, !preview.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("操作详情", systemImage: "terminal")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = preview
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            copiedPreview = true
                            _Concurrency.Task {
                                try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                                copiedPreview = false
                            }
                        } label: {
                            Label(copiedPreview ? "已复制" : "复制", systemImage: copiedPreview ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(copiedPreview ? .teal : .secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.vertical) {
                        Text(preview)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(maxHeight: 200)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }
            }

            if !detail.fields.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("附加参数")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(detail.fields) { field in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(field.label)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(field.value)
                                .font(field.isMonospaced ? .system(.caption, design: .monospaced) : .caption)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .themeCard(inset: 14)
    }

    private func questionCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("说明")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .themeCard(inset: 14)
    }

    private func optionsCard(_ options: [DesktopRequest.DesktopChoice]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("请选择一项")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(options) { option in
                Button {
                    submit(.approve, option.id)
                } label: {
                    HStack {
                        Text(option.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working)
            }
        }
        .themeCard(inset: 14)
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("你的回答")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("输入回答…", text: $answer, axis: .vertical)
                .lineLimit(2...6)
                .padding(12)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button {
                submit(.answer, answer)
            } label: {
                Text("提交回答")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(working || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .themeCard(inset: 14)
    }

    private var highRiskBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .padding(.top, 1)
            Text("这是高风险操作，批准后将在 Mac 上立即执行。请核对上方命令或目标路径无误后再确认。")
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.red.opacity(0.28), lineWidth: 0.75)
        )
    }

    private var approvalFooter: some View {
        VStack(spacing: 10) {
            Text(confirmHighRisk ? "再次点击右侧按钮即可批准执行" : "批准后桌面会立即继续执行；拒绝会把决定交还给 Agent。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button {
                    if confirmHighRisk {
                        confirmHighRisk = false
                    } else {
                        submit(.reject, "")
                    }
                } label: {
                    Text(confirmHighRisk ? "取消" : "拒绝")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working)

                if request.isHighRisk {
                    if !confirmHighRisk {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            confirmHighRisk = true
                        } label: {
                            Text("批准（需二次确认）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(working)
                    } else {
                        Button {
                            submit(.approve, "")
                        } label: {
                            Text("确认批准高风险操作")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(working)
                    }
                } else {
                    Button {
                        submit(.approve, "")
                    } label: {
                        Text("批准")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.teal, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.bar)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
    }

    private func submit(_ decision: DesktopLink.Decision, _ value: String) {
        UIImpactFeedbackGenerator(style: decision == .approve ? .medium : .light).impactOccurred()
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
