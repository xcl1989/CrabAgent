import AgentCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit

/// "桌面" tab: compact connection header, urgent approvals on top (only when
/// present), and a clean segmented switch between desktop Tasks and Sessions.
struct DesktopView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pendingNavigation: DesktopLinkInbox.Pending?
    @Binding var pendingPair: DesktopLinkInbox.Pair?
    @State private var network = NetworkPathObserver.shared
    @State private var showPairing = false
    @State private var activePairSeed: DesktopLinkInbox.Pair?
    @State private var showNewHandoff = false
    @State private var showDesktopSettings = false
    @State private var detailTarget: DetailTarget?
    @State private var confirmTarget: ConfirmTarget?
    @State private var sessionTarget: SessionTarget?
    @State private var meetingTarget: MeetingTarget?
    @State private var meetings: [DesktopMeeting] = []
    @State private var loadingMeetings = false
    @State private var meetingsError: String?
    @State private var showNewMeeting = false
    @State private var personalAppTarget: PersonalAppTarget?
    @State private var personalApps: [DesktopPersonalAppSummary] = []
    @State private var loadingPersonalApps = false
    @State private var personalAppsError: String?
    @State private var deepLinkNotice: String?
    @State private var segment: Segment = .tasks
    @State private var showAllDoneTasks = false
    @State private var showAllSessions = false
    @State private var sseGeneration = 0
    @State private var lockingCurtain = false

    private enum Segment: String, CaseIterable, Identifiable {
        case tasks, sessions, meetings, apps
        var id: Self { self }
    }

    private struct PersonalAppTarget: Identifiable, Hashable {
        let desktopID: UUID?
        let app: DesktopPersonalAppSummary
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(app.id)" }
    }

    private struct MeetingTarget: Identifiable, Hashable {
        let desktopID: UUID?
        let meeting: DesktopMeeting
        var id: String { "\(desktopID?.uuidString ?? "legacy")-\(meeting.id)" }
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
    private var desktopLabel: String { activeDesktop?.shortDisplayName ?? link.config?.serverURL.host ?? "桌面端" }
    private var otherDesktopRequests: [AggregatedDesktopRequest] { model.desktops.otherDesktopPendingRequests }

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
                            .accessibilityLabel("交给桌面新任务")
                            .disabled(link.config == nil)
                        Menu {
                            Button {
                                _Concurrency.Task {
                                    async let inactive: Void = model.desktops.refreshInactiveDesktops(force: true)
                                    await link.probe()
                                    await link.refresh(force: true)
                                    _ = await inactive
                                    syncDesktopWidgetSnapshot()
                                    sseGeneration &+= 1
                                }
                            } label: {
                                Label("刷新全部电脑", systemImage: "arrow.clockwise")
                            }
                            .disabled(link.config == nil)
                            Button {
                                showPairing = true
                            } label: {
                                Label("连接新电脑", systemImage: "qrcode.viewfinder")
                            }
                            Button {
                                showDesktopSettings = true
                            } label: {
                                Label("桌面端设置", systemImage: "gearshape")
                            }
                            if link.curtainStatus?.active == true {
                                Divider()
                                Button(role: .destructive) {
                                    stopCurtainAndLock()
                                } label: {
                                    Label("停止隐私挂机并锁屏", systemImage: "lock.fill")
                                }
                                .disabled(lockingCurtain)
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
                .onDisappear {
                    _Concurrency.Task {
                        await link.probe()
                        await link.refresh()
                        syncDesktopWidgetSnapshot()
                        sseGeneration &+= 1
                    }
                }
            }
            .onChange(of: pendingPair, initial: true) { _, pair in
                guard let pair else { return }
                pendingPair = nil
                activePairSeed = pair
                showPairing = true
            }
            .sheet(isPresented: $showNewHandoff) {
                DesktopHandoffSheet(desktopID: activeDesktopID) { result in
                    segment = .tasks
                    _Concurrency.Task {
                        let targetDesktopID = activeDesktopID
                        await link.refresh()
                        syncDesktopWidgetSnapshot()
                        let matchedTask: DesktopTask?
                        if let existing = link.tasks.first(where: { $0.id == result.taskID }) {
                            matchedTask = existing
                        } else {
                            matchedTask = try? await link.task(id: result.taskID)
                        }
                        if let task = matchedTask {
                            LiveActivityCoordinator.shared.startOrUpdateDesktopTask(
                                desktopName: desktopLabel,
                                iconName: activeDesktop?.platformIconName ?? "desktopcomputer",
                                desktopHost: link.config?.serverURL.host,
                                taskID: task.id,
                                title: task.title,
                                status: task.status,
                                stepSummary: "已派发到 \(desktopLabel)，正在执行…"
                            )
                            detailTarget = DetailTarget(desktopID: targetDesktopID, task: task)
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $showDesktopSettings) {
                DesktopSettingsView()
            }
            .navigationDestination(item: $detailTarget) { target in
                DesktopTaskView(task: target.task, desktopID: target.desktopID)
            }
            .navigationDestination(item: $sessionTarget) { target in
                DesktopSessionView(session: target.session, desktopID: target.desktopID)
            }
            .navigationDestination(item: $meetingTarget) { target in
                DesktopMeetingDetailView(meeting: target.meeting, desktopID: target.desktopID)
            }
            .navigationDestination(item: $personalAppTarget) { target in
                DesktopPersonalAppDetailView(summary: target.app, desktopID: target.desktopID)
            }
            .sheet(isPresented: $showNewMeeting) {
                NewDesktopMeetingSheet(desktopID: activeDesktopID) { created in
                    meetings.insert(created, at: 0)
                    meetingTarget = MeetingTarget(desktopID: activeDesktopID, meeting: created)
                }
            }
            .sheet(item: $confirmTarget) { target in
                RequestDecisionSheet(request: target.request) { decision, answer in
                    await decide(target.request, desktopID: target.desktopID, decision: decision, answer: answer)
                }
            }
            .task(id: "\(activeDesktopID?.uuidString ?? "legacy")-\(sseGeneration)-\(scenePhase == .active)") {
                network.start()
                guard scenePhase == .active, isPaired, link.config != nil else { return }
                // Background-sync inactive desktops without ever blocking SSE or the active host.
                let inactiveTask = _Concurrency.Task {
                    await model.desktops.refreshInactiveDesktops()
                    syncDesktopWidgetSnapshot()
                }
                defer { inactiveTask.cancel() }

                let wasReachable: Bool = {
                    if case .reachable = link.reachability { return true }
                    return false
                }()
                let recentlyProbed = wasReachable
                    && link.lastProbedAt.map { Date().timeIntervalSince($0) < 15 } == true
                if !recentlyProbed {
                    // Stay silent if already reachable so switching desktops never flashes gray.
                    await link.probe(silent: wasReachable)
                }
                let recentlyRefreshed = wasReachable
                    && link.lastRefreshedAt.map { Date().timeIntervalSince($0) < 5 } == true
                if !recentlyRefreshed {
                    await link.refresh()
                }
                syncDesktopWidgetSnapshot()
                await handlePendingNavigationIfNeeded()
                await subscribeGlobalSSE()
            }
            .onChange(of: network.pathRevision) { _, _ in
                guard scenePhase == .active, isPaired, link.config != nil else { return }
                URLSessionDesktopTransport.resetConnections()
                DesktopEventStream.resetConnections()
                _Concurrency.Task {
                    _Concurrency.Task {
                        await model.desktops.refreshInactiveDesktops(force: true)
                        syncDesktopWidgetSnapshot()
                    }
                    await link.probe()
                    await link.refresh()
                    syncDesktopWidgetSnapshot()
                    sseGeneration &+= 1
                }
            }
            .task(id: pendingNavigation?.token) {
                await handlePendingNavigationIfNeeded()
            }
            .task(id: "\(segment.rawValue)-\(activeDesktopID?.uuidString ?? "legacy")") {
                guard isPaired, link.config != nil else { return }
                if segment == .meetings {
                    await loadMeetings()
                } else if segment == .apps {
                    await loadPersonalApps()
                }
            }
            .refreshable {
                if link.config != nil {
                    async let inactive: Void = model.desktops.refreshInactiveDesktops(force: true)
                    if link.reachability != .reachable {
                        URLSessionDesktopTransport.resetConnections()
                        await link.probe()
                    }
                    await link.refresh(force: true)
                    if segment == .meetings {
                        await loadMeetings()
                    } else if segment == .apps {
                        await loadPersonalApps()
                    }
                    _ = await inactive
                    syncDesktopWidgetSnapshot()
                    if link.reachability != .reachable {
                        sseGeneration &+= 1
                    }
                }
            }
        }
    }

    // MARK: Unpaired

    private var unpaired: some View {
        ContentUnavailableView(
            "还没有连接电脑",
            systemImage: "desktopcomputer",
            description: Text(deepLinkNotice ?? "扫码配对后，可以把事情交给桌面端处理，在手机上跟进进度、审批、取回成果。手机和电脑需在同一 Wi-Fi，或通过 Tailscale 连接。")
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
            if model.desktops.desktops.count > 1 {
                desktopSwitcherSection
            }

            headerSection

            if let curtain = link.curtainStatus, curtain.active, link.config != nil {
                curtainSection(curtain)
            }

            if link.config == nil {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("这台电脑的配对授权已失效（可能已在桌面端移除）。", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        HStack(spacing: 10) {
                            Button("重新扫码配对") { showPairing = true }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            if let activeID = model.desktops.activeID {
                                Button("移除此电脑", role: .destructive) {
                                    model.desktops.remove(activeID)
                                    if !model.desktops.hasDesktop { link.unpair(); model.desktop.unpair() }
                                    syncDesktopWidgetSnapshot()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let notice = deepLinkNotice {
                Section {
                    HStack {
                        Label(notice, systemImage: "info.circle").foregroundStyle(.teal).font(.footnote)
                        Spacer()
                        Button("知道了") { deepLinkNotice = nil }.font(.caption)
                    }
                }
            }

            if let error = link.lastError, link.config != nil {
                Section {
                    HStack(alignment: .center, spacing: 8) {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).font(.footnote)
                        Spacer()
                        Button("重试") {
                            _Concurrency.Task {
                                URLSessionDesktopTransport.resetConnections()
                                await link.probe()
                                await link.refresh()
                                syncDesktopWidgetSnapshot()
                                sseGeneration &+= 1
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            if !link.requests.isEmpty {
                requestsSection
            }

            if !otherDesktopRequests.isEmpty {
                otherDesktopRequestsSection
            }

            if !link.runningAgents.isEmpty {
                runningAgentsSection
            }

            Section {
                Picker("视图", selection: $segment) {
                    Text(runningTasks.isEmpty ? "任务" : "任务 (\(runningTasks.count))").tag(Segment.tasks)
                    Text(link.sessions.isEmpty ? "会话" : "会话 (\(link.sessions.count))").tag(Segment.sessions)
                    Text(meetings.isEmpty ? "会议" : "会议 (\(meetings.count))").tag(Segment.meetings)
                    Text(personalApps.isEmpty ? "应用" : "应用 (\(personalApps.count))").tag(Segment.apps)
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
            case .meetings:
                meetingsContent
            case .apps:
                personalAppsContent
            }
        }
    }

    /// Horizontal multi-desktop switcher strip showing live online status,
    /// platform icon, and pending approval / running badges across all paired computers.
    private var desktopSwitcherSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.desktops.desktops) { desktop in
                        let dLink = model.desktops.link(for: desktop)
                        let isSelected = desktop.id == model.desktops.activeID
                        let dotColor = Self.dotColor(for: dLink)
                        let pendingCount = dLink.requests.count
                        let runningCount = dLink.runningAgents.count
                        Button {
                            if !isSelected {
                                UISelectionFeedbackGenerator().selectionChanged()
                                model.desktops.setActive(desktop.id)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(dotColor)
                                    .frame(width: 7, height: 7)
                                Image(systemName: desktop.platformIconName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.teal : Color.secondary)
                                Text(desktop.shortDisplayName)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                if pendingCount > 0 {
                                    Text("\(pendingCount)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange, in: Capsule())
                                        .foregroundStyle(.white)
                                } else if runningCount > 0 {
                                    HStack(spacing: 2) {
                                        Image(systemName: "bolt.fill")
                                            .font(.system(size: 8))
                                        Text("\(runningCount)")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                    }
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.teal.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.teal)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.teal.opacity(0.14) : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(isSelected ? Color.teal.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    /// Single compact status strip: active desktop name + live online/offline dot.
    private var headerSection: some View {
        Section {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: activeDesktop?.platformIconName ?? "desktopcomputer")
                        .font(.title3)
                        .foregroundStyle(statusColor == .green ? .teal : .secondary)
                        .frame(width: 28, height: 28)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(activeDesktop?.name ?? link.config?.serverURL.host ?? "桌面端")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let platform = activeDesktop?.inferredPlatform, platform != .unknown {
                            Text(platform.label)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusTextColor)
                        .lineLimit(2)
                }
                Spacer()
                if link.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if model.desktops.desktops.count > 1 {
                    let online = model.desktops.onlineDesktopCount
                    let total = model.desktops.desktops.count
                    Text("\(online)/\(total) 在线")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((online > 0 ? Color.teal : Color.orange).opacity(0.12), in: Capsule())
                        .foregroundStyle(online > 0 ? Color.teal : Color.orange)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private static func dotColor(for targetLink: DesktopLink) -> Color {
        guard targetLink.config != nil else { return .orange }
        switch targetLink.reachability {
        case .reachable: return .green
        case .checking: return .gray
        case .unreachable: return .orange
        }
    }

    private var statusColor: Color { Self.dotColor(for: link) }

    private var statusTextColor: Color {
        guard link.config != nil else { return .orange }
        switch link.reachability {
        case .reachable: return .secondary
        case .checking: return .secondary
        case .unreachable: return .orange
        }
    }

    private var statusText: String {
        guard link.config != nil else { return "配对已失效，请重新扫码" }
        switch link.reachability {
        case .reachable:
            let via = link.activeTransportLabel
            if let ms = link.latencyMs {
                return "已连接 · \(via) · \(ms)ms"
            }
            return "已连接 · \(via)"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上（\(why)）"
        }
    }

    private func curtainSection(_ curtain: DesktopCurtainStatus) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(.indigo)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(desktopLabel) 正在隐私挂机")
                            .font(.subheadline.weight(.semibold))
                        Text(curtainRemainingText(curtain.remainingSeconds))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Button(role: .destructive) {
                    stopCurtainAndLock()
                } label: {
                    HStack {
                        if lockingCurtain {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "lock.fill")
                        }
                        Text(lockingCurtain ? "正在停止并锁屏…" : "停止挂机并立即锁屏")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(lockingCurtain)
            }
            .padding(.vertical, 4)
        }
    }

    private func curtainRemainingText(_ remainingSeconds: Int) -> String {
        guard remainingSeconds > 0 else { return "屏幕已由幕布遮挡，碰触键鼠将自动锁屏" }
        let mins = remainingSeconds / 60
        if mins >= 60 {
            return "幕布已覆盖屏幕 · 约 \(mins / 60) 小时 \(mins % 60) 分钟后自动锁屏"
        }
        return "幕布已覆盖屏幕 · 约 \(max(1, mins)) 分钟后自动锁屏"
    }

    private func stopCurtainAndLock() {
        guard !lockingCurtain else { return }
        lockingCurtain = true
        _Concurrency.Task {
            defer { lockingCurtain = false }
            do {
                _ = try await link.exitCurtain(lockScreen: true)
                deepLinkNotice = "已远程停止挂机并锁定 \(desktopLabel)"
                await link.refresh(force: true)
                syncDesktopWidgetSnapshot()
            } catch let err as DesktopLinkError {
                deepLinkNotice = "远程锁屏失败：\(err.message)"
            } catch {
                deepLinkNotice = "远程锁屏失败：\(error.localizedDescription)"
            }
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

    private var otherDesktopRequestsSection: some View {
        Section {
            ForEach(otherDesktopRequests) { item in
                Button {
                    confirmTarget = ConfirmTarget(desktopID: item.desktopID, request: item.request)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: item.platformIcon)
                                .font(.caption2.weight(.semibold))
                            Text(item.desktopShortName)
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.12), in: Capsule())
                        .foregroundStyle(.teal)
                        RequestRow(request: item.request)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            HStack(spacing: 6) {
                Text("其他电脑等你处理")
                Text("\(otherDesktopRequests.count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: Running Agents

    private var runningAgentsSection: some View {
        Section {
            ForEach(link.runningAgents) { agent in
                Button {
                    let targetSession = link.sessions.first(where: { $0.sessionID == agent.sessionID })
                        ?? DesktopSessionSummary(
                            sessionID: agent.sessionID,
                            title: agent.title.isEmpty ? (agent.displayName ?? "桌面会话") : agent.title,
                            workspace: agent.workspace.isEmpty ? nil : agent.workspace,
                            model: agent.model.isEmpty ? nil : agent.model,
                            agent: agent.agentName
                        )
                    sessionTarget = SessionTarget(desktopID: activeDesktopID, session: targetSession)
                } label: {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.isSubAgent
                                 ? "子 Agent：\(agent.displayName ?? agent.agentName ?? "执行中")"
                                 : (agent.title.isEmpty ? "桌面会话执行中" : agent.title))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                if !agent.model.isEmpty {
                                    Text(agent.model)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if agent.elapsed > 0 {
                                    Text("已运行 \(Self.formatElapsed(agent.elapsed))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.teal)
                                }
                            }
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
            HStack(spacing: 6) {
                Text("桌面正在运行")
                Text("\(link.runningAgents.count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.teal.opacity(0.16), in: Capsule())
                    .foregroundStyle(.teal)
            }
        }
    }

    private static func formatElapsed(_ seconds: Double) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let mins = total / 60
        let secs = total % 60
        if mins < 60 { return "\(mins)m \(secs)s" }
        return "\(mins / 60)h \(mins % 60)m"
    }

    // MARK: Tasks

    @ViewBuilder
    private var tasksContent: some View {
        if desktopTasks.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("暂无桌面任务", systemImage: "checklist")
                } description: {
                    Text("点右上角新建，或在「助手」对话里直接让桌面端帮你处理电脑上的事。")
                } actions: {
                    Button("交给桌面新任务") { showNewHandoff = true }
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

    // MARK: Personal Apps (V2 Lightweight Mobile Consumer)

    @ViewBuilder
    private var personalAppsContent: some View {
        if let personalAppsError {
            Section {
                HStack {
                    Label(personalAppsError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("重试") { _Concurrency.Task { await loadPersonalApps() } }
                        .font(.caption.weight(.semibold))
                }
            }
        }
        if loadingPersonalApps && personalApps.isEmpty {
            Section {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载个人应用…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
        } else if personalApps.isEmpty {
            Section {
                ContentUnavailableView(
                    "暂无个人应用",
                    systemImage: "square.grid.2x2",
                    description: Text("在桌面端「工作台 → 个人应用」创建应用（如家庭车辆、经营助手）后，手机可随时查看记录、快捷录入并确认受控动作。")
                )
            }
        } else {
            Section {
                ForEach(personalApps) { app in
                    Button {
                        personalAppTarget = PersonalAppTarget(desktopID: activeDesktopID, app: app)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.body)
                                .foregroundStyle(.teal)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text("查看记录 · 快捷录入 · 确认动作")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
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
                Text("个人应用 · \(personalApps.count)")
            }
        }
    }

    private func loadPersonalApps() async {
        guard link.config != nil else { return }
        loadingPersonalApps = true
        defer { loadingPersonalApps = false }
        personalAppsError = nil
        do {
            personalApps = try await link.fetchPersonalApps()
        } catch {
            personalAppsError = error.localizedDescription
        }
    }

    // MARK: Meetings

    @ViewBuilder
    private var meetingsContent: some View {
        if let meetingsError {
            Section {
                HStack {
                    Label(meetingsError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("重试") { _Concurrency.Task { await loadMeetings() } }
                        .font(.caption.weight(.semibold))
                }
            }
        }
        if loadingMeetings && meetings.isEmpty {
            Section {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载桌面会议记录…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
        } else if meetings.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("暂无桌面会议", systemImage: "person.3")
                } description: {
                    Text("在桌面端或手机「语音速记 → 会议记录」同步后，会议纪要与行动项会显示在这里。")
                } actions: {
                    Button("新建桌面会议") { showNewMeeting = true }
                        .buttonStyle(.bordered)
                }
            }
        } else {
            Section {
                ForEach(meetings) { m in
                    Button {
                        meetingTarget = MeetingTarget(desktopID: activeDesktopID, meeting: m)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: m.hasMinutes ? "doc.text.fill" : "waveform")
                                .font(.body)
                                .foregroundStyle(m.hasMinutes ? .teal : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.displayTitle)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(m.templateDisplayName)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.teal.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.teal)
                                    if let dur = m.formattedDuration {
                                        Text(dur)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if m.hasMinutes {
                                        Text("已出纪要")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                    } else {
                                        Text("\(m.noteCount) 条记录")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            _Concurrency.Task { await deleteMeeting(m) }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                Button {
                    showNewMeeting = true
                } label: {
                    Label("新建桌面会议", systemImage: "plus.circle")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.teal)
                }
            } header: {
                Text("桌面会议 · \(meetings.count)")
            }
        }
    }

    private func loadMeetings() async {
        guard link.config != nil else { return }
        loadingMeetings = true
        defer { loadingMeetings = false }
        meetingsError = nil
        do {
            let resp = try await link.fetchMeetings(limit: 50)
            meetings = resp.meetings
        } catch {
            meetingsError = error.localizedDescription
        }
    }

    private func deleteMeeting(_ meeting: DesktopMeeting) async {
        do {
            try await link.deleteMeeting(id: meeting.id)
            meetings.removeAll { $0.id == meeting.id }
        } catch {
            meetingsError = error.localizedDescription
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
                    description: Text("桌面端的近期对话会显示在这里，点开即可继续聊。")
                )
            }
        } else {
            let visibleSessions = showAllSessions ? link.sessions : Array(link.sessions.prefix(12))
            Section {
                ForEach(visibleSessions) { session in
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
                if link.sessions.count > 12 {
                    Button(showAllSessions ? "收起" : "查看全部 \(link.sessions.count) 个会话") {
                        showAllSessions.toggle()
                    }
                    .font(.footnote)
                    .foregroundStyle(.teal)
                }
            }
        }
    }

    // MARK: SSE & Actions

    private func subscribeGlobalSSE() async {
        var attempt = 0
        var lastTaskRefresh = Date.distantPast
        while !_Concurrency.Task.isCancelled {
            guard scenePhase == .active, link.config != nil, let stream = link.eventStream(sessionID: nil) else { return }
            do {
                for try await event in stream {
                    attempt = 0
                    switch event {
                    case .confirmRequest, .inputRequest, .requestResolved:
                        lastTaskRefresh = Date()
                        await link.refresh()
                        syncDesktopWidgetSnapshot()
                    case .taskUpdated:
                        let now = Date()
                        guard now.timeIntervalSince(lastTaskRefresh) >= 1.5 else { continue }
                        lastTaskRefresh = now
                        await link.refresh()
                        syncDesktopWidgetSnapshot()
                    default:
                        break
                    }
                }
            } catch DesktopLinkError.unauthorized {
                link.unpair()
                syncDesktopWidgetSnapshot()
                return
            } catch {
                if _Concurrency.Task.isCancelled { return }
            }
            attempt = min(attempt + 1, 5)
            if attempt >= 2, (link.config?.candidateURLs.count ?? 0) > 1 {
                await link.probe(silent: true)
            }
            let delay = min(30.0, pow(2.0, Double(attempt)))
            try? await _Concurrency.Task.sleep(for: .seconds(delay))
        }
    }

    private func syncDesktopWidgetSnapshot() {
        let existing = WidgetSnapshotStore.load()
        let nextDesktopName = isPaired ? (activeDesktop?.shortDisplayName ?? link.config?.serverURL.host ?? "桌面端") : nil
        let nextOnline: Bool
        if case .reachable = link.reachability, link.config != nil {
            nextOnline = true
        } else {
            nextOnline = false
        }
        let nextOpen = runningTasks.count
        let nextApprovals = model.desktops.hasDesktop ? model.desktops.totalPendingApprovals : link.requests.count
        guard existing.desktopName != nextDesktopName
            || existing.desktopOnline != nextOnline
            || existing.openDesktopTasks != nextOpen
            || existing.pendingApprovals != nextApprovals
        else { return }
        var snap = existing
        snap.desktopName = nextDesktopName
        snap.desktopOnline = nextOnline
        snap.openDesktopTasks = nextOpen
        snap.pendingApprovals = nextApprovals
        snap.updatedAt = .now
        WidgetSnapshotStore.save(snap)
        WidgetCenter.shared.reloadTimelines(ofKind: "com.crabagent.ios.desktop")
    }

    /// Excludes email-extracted background reminders (`source == "email"`) so
    /// the Desktop tab only shows real desktop agent execution tasks.
    private var desktopTasks: [DesktopTask] { link.tasks.filter { $0.source != "email" } }
    private var runningTasks: [DesktopTask] { desktopTasks.filter(\.isOpen) }
    private var recentTasks: [DesktopTask] { desktopTasks.filter { !$0.isOpen } }

    private func decide(_ request: DesktopRequest, desktopID: UUID?, decision: DesktopLink.Decision, answer: String) async -> String? {
        let targetLink = desktopID.flatMap { model.desktops.link(for: $0) } ?? link
        do {
            try await targetLink.decide(request, decision: decision, answer: answer)
            await targetLink.refresh()
            syncDesktopWidgetSnapshot()
            return nil
        } catch let e as DesktopLinkError {
            if case .conflict = e {
                await targetLink.refresh()
                syncDesktopWidgetSnapshot()
            }
            return e.message
        } catch {
            return error.localizedDescription
        }
    }

    private func handlePendingNavigationIfNeeded() async {
        guard let pending = pendingNavigation else { return }
        pendingNavigation = nil
        guard isPaired else {
            deepLinkNotice = "请先扫码连接电脑，再查看对应的桌面任务或审批。"
            return
        }
        if let host = pending.desktopHost, !host.isEmpty {
            if let matched = model.desktops.desktop(matchingHost: host) {
                model.desktops.setActive(matched.id)
            } else {
                deepLinkNotice = "未找到名为「\(host)」的已配对电脑，已为你显示当前连接的电脑。"
            }
        }
        let targetDesktopID = model.desktops.activeID
        let targetLink = targetDesktopID.flatMap { model.desktops.link(for: $0) } ?? link
        await targetLink.refresh()
        syncDesktopWidgetSnapshot()
        if let key = pending.requestKey, !key.isEmpty {
            if let req = targetLink.requests.first(where: { $0.requestKey == key }) {
                confirmTarget = ConfirmTarget(desktopID: targetDesktopID, request: req)
                deepLinkNotice = nil
                return
            } else if let sid = pending.sessionID, !sid.isEmpty {
                deepLinkNotice = "这条审批已在其他端处理或过期，已为你打开对应会话。"
                openDesktopSession(sessionID: sid, desktopID: targetDesktopID, using: targetLink)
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
            return
        }
        if let sid = pending.sessionID, !sid.isEmpty {
            segment = .sessions
            openDesktopSession(sessionID: sid, desktopID: targetDesktopID, using: targetLink)
        }
    }

    private func openDesktopSession(sessionID: String, desktopID: UUID?, using targetLink: DesktopLink) {
        let summary = targetLink.sessions.first(where: { $0.sessionID == sessionID })
            ?? DesktopSessionSummary(sessionID: sessionID, title: "桌面会话")
        sessionTarget = SessionTarget(desktopID: desktopID, session: summary)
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

/// Modern card-based approval / input / choice / human_step / review sheet.
/// High-risk requests require a second explicit tap; nothing is approved by opening.
struct RequestDecisionSheet: View {
    let request: DesktopRequest
    let onDecide: (DesktopLink.Decision, String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var answer = ""
    @State private var confirmHighRisk = false
    @State private var working = false
    @State private var submitError: String?
    @State private var copiedPreview = false

    private var detail: DesktopRequestDetail { request.parsedDetail }

    private var hasOptions: Bool {
        if let options = request.options, !options.isEmpty { return true }
        return false
    }

    /// Shows the bottom Approve/Reject (or Done/Reject) bar for approval,
    /// human_step, review, and any non-input request without options.
    private var showsApprovalFooter: Bool {
        !hasOptions && request.requestType != "input"
    }

    private var approveButtonTitle: String {
        switch request.requestType {
        case "human_step": return "我已完成"
        case "review": return "确认通过"
        default: return "批准"
        }
    }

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
                    if let submitError {
                        Label(submitError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(request.kindLabel)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(working)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(working)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showsApprovalFooter {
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
            Text("这是高风险操作，批准后将在目标电脑上立即执行。请核对上方命令或目标路径无误后再确认。")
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
            if confirmHighRisk {
                highRiskBanner
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Text(confirmHighRisk ? "再次点击右侧按钮即可批准执行" : (request.requestType == "human_step" ? "完成所需人工操作后点击右侧按钮继续。" : "批准后桌面会立即继续执行；拒绝会把决定交还给 Agent。"))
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
                            Text("\(approveButtonTitle)（需二次确认）")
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
                            Group {
                                if working {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("确认批准高风险操作")
                                }
                            }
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
                        Group {
                            if working {
                                ProgressView().tint(.white)
                            } else {
                                Text(approveButtonTitle)
                            }
                        }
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
        submitError = nil
        _Concurrency.Task {
            let err = await onDecide(decision, value)
            working = false
            if let err {
                submitError = err
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } else {
                dismiss()
            }
        }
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
