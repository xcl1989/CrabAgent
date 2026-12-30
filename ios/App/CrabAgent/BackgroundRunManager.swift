import ActivityKit
import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// Keeps in-flight assistant turns and document imports alive across brief
/// app switches (`UIApplication.beginBackgroundTask`) and, on iOS 26+,
/// requests `BGContinuedProcessingTask` for longer user-initiated runs.
@MainActor
final class BackgroundRunManager {
    static let shared = BackgroundRunManager()
    static let continuedTaskPrefix = "com.crabagent.ios.continued-run."

    private struct ActiveToken {
        var uiTaskID: UIBackgroundTaskIdentifier
        var onExpire: (@MainActor () -> Void)?
        var continuedIdentifier: String?
        var completed = false
        var finishContinued: ((Bool) -> Void)?
        var progressTask: _Concurrency.Task<Void, Never>?
    }

    private var active: [UUID: ActiveToken] = [:]
    private var pendingContinuedHandlers: [String: UUID] = [:]

    private init() {}

    /// Wrap an async user-initiated operation (chat turn, OCR import, etc.)
    /// with background keep-alive and optional completion notification if the
    /// user switched away while it finished.
    func runProtected<T>(
        name: String,
        title: String,
        enableContinuedProcessing: Bool = true,
        notifyOnBackgroundCompletion: Bool = true,
        onExpire: (@MainActor () -> Void)? = nil,
        operation: () async -> T
    ) async -> T {
        let tokenID = begin(
            name: name,
            title: title,
            enableContinuedProcessing: enableContinuedProcessing,
            onExpire: onExpire
        )
        let result = await operation()
        end(
            tokenID,
            success: true,
            notifyTitle: notifyOnBackgroundCompletion ? "CrabAgent 已完成回复" : nil,
            notifyBody: notifyOnBackgroundCompletion ? title : nil
        )
        return result
    }

    func begin(
        name: String,
        title: String,
        enableContinuedProcessing: Bool = true,
        onExpire: (@MainActor () -> Void)? = nil
    ) -> UUID {
        let id = UUID()
        var uiID: UIBackgroundTaskIdentifier = .invalid
        uiID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            _Concurrency.Task { @MainActor [weak self] in
                self?.handleUIExpiration(id)
            }
        }
        active[id] = ActiveToken(uiTaskID: uiID, onExpire: onExpire)

        if enableContinuedProcessing, #available(iOS 26.0, *) {
            submitContinuedTask(for: id, title: title)
        }
        return id
    }

    func end(_ id: UUID, success: Bool = true, notifyTitle: String? = nil, notifyBody: String? = nil) {
        guard var token = active.removeValue(forKey: id) else { return }
        token.completed = true
        token.progressTask?.cancel()
        if let finish = token.finishContinued {
            finish(success)
        }
        if let cid = token.continuedIdentifier {
            pendingContinuedHandlers.removeValue(forKey: cid)
        }
        if token.uiTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(token.uiTaskID)
        }
        if success,
           UIApplication.shared.applicationState == .background,
           let notifyTitle, !notifyTitle.isEmpty {
            postBackgroundDoneNotification(title: notifyTitle, body: notifyBody ?? "")
        }
    }

    private func handleUIExpiration(_ id: UUID) {
        guard var token = active[id] else { return }
        // If iOS 26 continued processing is actively holding execution, only
        // release the short UIBackgroundTask token without cancelling the run.
        let hasContinued = token.finishContinued != nil
        if token.uiTaskID != .invalid {
            let toEnd = token.uiTaskID
            token.uiTaskID = .invalid
            active[id] = token
            UIApplication.shared.endBackgroundTask(toEnd)
        }
        if !hasContinued {
            token.onExpire?()
        }
    }

    @available(iOS 26.0, *)
    private func submitContinuedTask(for tokenID: UUID, title: String) {
        let suffix = String(tokenID.uuidString.prefix(8))
        let identifier = Self.continuedTaskPrefix + suffix
        pendingContinuedHandlers[identifier] = tokenID
        if var token = active[tokenID] {
            token.continuedIdentifier = identifier
            active[tokenID] = token
        }

        // Swift checks inherited MainActor isolation on callback entry,
        // before any Task inside the closure can hop to the main actor.
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier, using: .main
        ) { [weak self] bgTask in
            guard let continued = bgTask as? BGContinuedProcessingTask else {
                bgTask.setTaskCompleted(success: false)
                return
            }
            _Concurrency.Task { @MainActor [weak self] in
                self?.attach(continuedTask: continued, identifier: identifier)
            }
        }
        guard registered else {
            pendingContinuedHandlers.removeValue(forKey: identifier)
            return
        }

        let shortTitle = String(title.prefix(40))
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: "CrabAgent 正在处理",
            subtitle: shortTitle.isEmpty ? "正在生成回复…" : shortTitle
        )
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            pendingContinuedHandlers.removeValue(forKey: identifier)
        }
    }

    @available(iOS 26.0, *)
    private func attach(continuedTask: BGContinuedProcessingTask, identifier: String) {
        guard let tokenID = pendingContinuedHandlers[identifier],
              var token = active[tokenID], !token.completed else {
            continuedTask.setTaskCompleted(success: true)
            return
        }

        continuedTask.progress.totalUnitCount = 100
        continuedTask.progress.completedUnitCount = 10

        continuedTask.expirationHandler = Self.makeExpirationHandler(manager: self, tokenID: tokenID)

        token.finishContinued = { success in
            continuedTask.progress.completedUnitCount = 100
            continuedTask.setTaskCompleted(success: success)
        }
        // Periodic progress pulse prevents the scheduler from considering an
        // active network stream stalled.
        token.progressTask = _Concurrency.Task { @MainActor [weak self] in
            var step: Int64 = 15
            while !_Concurrency.Task.isCancelled {
                try? await _Concurrency.Task.sleep(for: .seconds(3))
                guard let self, self.active[tokenID] != nil else { break }
                if step < 92 {
                    step += 5
                    continuedTask.progress.completedUnitCount = step
                }
            }
        }
        active[tokenID] = token
    }

    /// Build the non-Sendable ObjC expiration callback outside `@MainActor`
    /// isolation so BGTaskScheduler can invoke it on any queue without tripping
    /// Swift 6's main-actor executor assertion.
    private nonisolated static func makeExpirationHandler(
        manager: BackgroundRunManager,
        tokenID: UUID
    ) -> () -> Void {
        { [weak manager] in
            _Concurrency.Task { @MainActor [weak manager] in
                guard let manager, let expired = manager.active[tokenID] else { return }
                expired.onExpire?()
                manager.end(tokenID, success: false)
            }
        }
    }

    private func postBackgroundDoneNotification(title: String, body: String) {
        _Concurrency.Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body.isEmpty ? "返回 CrabAgent 查看结果。" : String(body.prefix(80))
            content.sound = .default
            let req = UNNotificationRequest(
                identifier: "crabagent.bg-done.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            try? await center.add(req)
        }
    }
}

// MARK: - Unified Live Activity Preference & Coordinator

enum LiveActivityPreference {
    private static let key = "com.crabagent.ios.liveActivity.enabled"

    static var enabled: Bool {
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    @MainActor
    static func set(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
        if !value {
            LiveActivityCoordinator.shared.endAllImmediately()
        }
    }
}

/// Central Live Activity manager unifying local phone assistant runs, remote
/// desktop sessions, and remote desktop tasks with anti-spam delay, background
/// transition flushing, and ActivityKit update throttling.
@MainActor
final class LiveActivityCoordinator {
    static let shared = LiveActivityCoordinator()

    private struct PendingStart {
        var attributes: DesktopTaskActivityAttributes
        var state: DesktopTaskActivityAttributes.ContentState
        var timerTask: _Concurrency.Task<Void, Never>?
    }

    private struct LastUpdate {
        let status: String
        let summary: String
        let approvals: Int
        let at: Date
    }

    private var pendingStarts: [String: PendingStart] = [:]
    private var lastUpdates: [String: LastUpdate] = [:]

    private init() {}

    static func assistantKey(_ conversationID: String) -> String {
        "assistant:\(conversationID.isEmpty ? "active" : conversationID)"
    }

    static func desktopSessionKey(host: String?, sessionID: String) -> String {
        "session:\(host ?? ""):\(sessionID)"
    }

    static func desktopTaskKey(_ taskID: Int) -> String {
        "task:\(taskID)"
    }

    func isTracking(activityKey: String) -> Bool {
        if pendingStarts[activityKey] != nil { return true }
        return Activity<DesktopTaskActivityAttributes>.activities.contains { $0.attributes.activityKey == activityKey }
    }

    // MARK: Phone Assistant

    /// Starts tracking a local phone assistant turn. Delays briefly (`delaySeconds`)
    /// in foreground so sub-second replies never flash the Dynamic Island; if the
    /// user swipes away before the delay expires, `flushPendingStartsForBackground`
    /// starts it immediately during `.inactive`.
    func beginAssistantRun(
        conversationID: String,
        assistantName: String,
        title: String,
        delaySeconds: TimeInterval = 1.5
    ) {
        guard LiveActivityPreference.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let key = Self.assistantKey(conversationID)
        let cleanTitle = Self.compactText(title, fallback: "手机助手对话", limit: 48)
        let attrs = DesktopTaskActivityAttributes(
            activityKey: key,
            kind: .assistant,
            desktopName: assistantName.isEmpty ? "助理" : assistantName,
            iconName: "sparkles",
            conversationID: conversationID,
            taskTitle: cleanTitle,
            startedAt: Date()
        )
        let initialState = DesktopTaskActivityAttributes.ContentState(
            status: "thinking",
            stepSummary: "正在思考…",
            pendingApprovals: 0,
            updatedAt: Date()
        )
        pendingStarts[key]?.timerTask?.cancel()
        if delaySeconds <= 0 || UIApplication.shared.applicationState != .active {
            pendingStarts[key] = nil
            commitStartOrUpdate(attributes: attrs, state: initialState, createIfMissing: true, force: true)
            return
        }
        var pending = PendingStart(attributes: attrs, state: initialState, timerTask: nil)
        pending.timerTask = _Concurrency.Task { @MainActor [weak self] in
            try? await _Concurrency.Task.sleep(for: .milliseconds(Int(delaySeconds * 1000)))
            guard !_Concurrency.Task.isCancelled, let self, let ready = self.pendingStarts.removeValue(forKey: key) else {
                return
            }
            self.commitStartOrUpdate(attributes: ready.attributes, state: ready.state, createIfMissing: true, force: true)
        }
        pendingStarts[key] = pending
    }

    func updateAssistantRun(
        conversationID: String,
        status: String,
        stepSummary: String,
        pendingApprovals: Int = 0
    ) {
        guard LiveActivityPreference.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let key = Self.assistantKey(conversationID)
        let state = DesktopTaskActivityAttributes.ContentState(
            status: status,
            stepSummary: Self.compactText(stepSummary, fallback: "正在处理…", limit: 88),
            pendingApprovals: pendingApprovals,
            updatedAt: Date()
        )
        if var pending = pendingStarts[key] {
            pending.state = state
            // Promote immediately on approval requests so the user sees it right away.
            if pendingApprovals > 0 || status == "waiting_user" {
                pending.timerTask?.cancel()
                pendingStarts[key] = nil
                commitStartOrUpdate(attributes: pending.attributes, state: state, createIfMissing: true, force: true)
            } else {
                pendingStarts[key] = pending
            }
            return
        }
        let existingAttrs = Activity<DesktopTaskActivityAttributes>.activities
            .first(where: { $0.attributes.activityKey == key })?.attributes
        guard let attrs = existingAttrs else { return }
        commitStartOrUpdate(attributes: attrs, state: state, createIfMissing: false, force: false)
    }

    func endAssistantRun(
        conversationID: String,
        finalStatus: String,
        summary: String,
        immediate: Bool = false
    ) {
        let key = Self.assistantKey(conversationID)
        if let pending = pendingStarts.removeValue(forKey: key) {
            pending.timerTask?.cancel()
            // Never started (fast reply while in foreground) -> stay silent.
            return
        }
        let state = DesktopTaskActivityAttributes.ContentState(
            status: finalStatus,
            stepSummary: Self.compactText(summary, fallback: finalStatus == "done" ? "已生成回复，点此查看" : "已结束", limit: 88),
            pendingApprovals: 0,
            updatedAt: Date()
        )
        lastUpdates[key] = nil
        _Concurrency.Task {
            await Self.applyEnd(activityKey: key, state: state, immediate: immediate || finalStatus == "cancelled")
        }
    }

    // MARK: Desktop Session

    func startOrUpdateDesktopSession(
        desktopName: String,
        iconName: String,
        desktopHost: String?,
        sessionID: String,
        title: String,
        status: String,
        stepSummary: String,
        pendingApprovals: Int = 0,
        createIfMissing: Bool = true
    ) {
        guard LiveActivityPreference.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let key = Self.desktopSessionKey(host: desktopHost, sessionID: sessionID)
        let attrs = DesktopTaskActivityAttributes(
            activityKey: key,
            kind: .desktopSession,
            desktopName: desktopName.isEmpty ? "桌面端" : desktopName,
            iconName: iconName.isEmpty ? "desktopcomputer" : iconName,
            desktopHost: desktopHost,
            sessionID: sessionID,
            taskTitle: Self.compactText(title, fallback: "桌面会话", limit: 48),
            startedAt: Date()
        )
        let state = DesktopTaskActivityAttributes.ContentState(
            status: status,
            stepSummary: Self.compactText(stepSummary, fallback: "桌面端处理中…", limit: 88),
            pendingApprovals: pendingApprovals,
            updatedAt: Date()
        )
        commitStartOrUpdate(attributes: attrs, state: state, createIfMissing: createIfMissing, force: pendingApprovals > 0)
    }

    func endDesktopSession(
        desktopHost: String?,
        sessionID: String,
        finalStatus: String,
        summary: String,
        immediate: Bool = false
    ) {
        let key = Self.desktopSessionKey(host: desktopHost, sessionID: sessionID)
        if let pending = pendingStarts.removeValue(forKey: key) {
            pending.timerTask?.cancel()
        }
        lastUpdates[key] = nil
        let state = DesktopTaskActivityAttributes.ContentState(
            status: finalStatus,
            stepSummary: Self.compactText(summary, fallback: finalStatus == "done" ? "桌面端已完成回复" : "已结束", limit: 88),
            pendingApprovals: 0,
            updatedAt: Date()
        )
        _Concurrency.Task {
            await Self.applyEnd(activityKey: key, state: state, immediate: immediate || finalStatus == "cancelled")
        }
    }

    // MARK: Desktop Task

    @discardableResult
    func startOrUpdateDesktopTask(
        desktopName: String,
        iconName: String,
        desktopHost: String?,
        taskID: Int,
        title: String,
        status: String,
        stepSummary: String,
        pendingApprovals: Int = 0,
        createIfMissing: Bool = true,
        respectPreference: Bool = true
    ) -> Bool {
        if respectPreference && !LiveActivityPreference.enabled { return false }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        let key = Self.desktopTaskKey(taskID)
        let attrs = DesktopTaskActivityAttributes(
            activityKey: key,
            kind: .desktopTask,
            desktopName: desktopName.isEmpty ? "桌面端" : desktopName,
            iconName: iconName.isEmpty ? "desktopcomputer" : iconName,
            desktopHost: desktopHost,
            taskID: taskID,
            taskTitle: Self.compactText(title, fallback: "桌面任务 #\(taskID)", limit: 48),
            startedAt: Date()
        )
        let state = DesktopTaskActivityAttributes.ContentState(
            status: status,
            stepSummary: Self.compactText(stepSummary, fallback: "桌面执行中…", limit: 88),
            pendingApprovals: pendingApprovals,
            updatedAt: Date()
        )
        commitStartOrUpdate(attributes: attrs, state: state, createIfMissing: createIfMissing, force: pendingApprovals > 0 || createIfMissing)
        return true
    }

    func endDesktopTask(
        taskID: Int,
        finalStatus: String,
        summary: String,
        immediate: Bool = false
    ) {
        let key = Self.desktopTaskKey(taskID)
        if let pending = pendingStarts.removeValue(forKey: key) {
            pending.timerTask?.cancel()
        }
        lastUpdates[key] = nil
        let state = DesktopTaskActivityAttributes.ContentState(
            status: finalStatus,
            stepSummary: Self.compactText(summary, fallback: "已结束", limit: 88),
            pendingApprovals: 0,
            updatedAt: Date()
        )
        _Concurrency.Task {
            await Self.applyEnd(activityKey: key, state: state, immediate: immediate || finalStatus == "cancelled")
        }
    }

    // MARK: Lifecycle

    /// Immediately promotes any delayed assistant runs as the app transitions
    /// to `.inactive` (before iOS locks down `Activity.request` in `.background`).
    func flushPendingStartsForBackground() {
        guard LiveActivityPreference.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let items = pendingStarts
        pendingStarts.removeAll()
        for (_, pending) in items {
            pending.timerTask?.cancel()
            commitStartOrUpdate(attributes: pending.attributes, state: pending.state, createIfMissing: true, force: true)
        }
    }

    func endAllImmediately() {
        for (_, pending) in pendingStarts { pending.timerTask?.cancel() }
        pendingStarts.removeAll()
        lastUpdates.removeAll()
        _Concurrency.Task {
            await Self.applyEndAll()
        }
    }

    // MARK: Private

    private func commitStartOrUpdate(
        attributes: DesktopTaskActivityAttributes,
        state: DesktopTaskActivityAttributes.ContentState,
        createIfMissing: Bool,
        force: Bool
    ) {
        let key = attributes.activityKey
        let now = Date()
        if !force, let prev = lastUpdates[key] {
            let statusChanged = prev.status != state.status || prev.approvals != state.pendingApprovals
            if !statusChanged {
                if prev.summary == state.stepSummary { return }
                if now.timeIntervalSince(prev.at) < 1.2 { return }
            }
        }
        lastUpdates[key] = LastUpdate(
            status: state.status,
            summary: state.stepSummary,
            approvals: state.pendingApprovals,
            at: now
        )
        _Concurrency.Task {
            _ = await Self.applyUpdate(attributes: attributes, state: state, createIfMissing: createIfMissing)
        }
    }

    private static func compactText(_ raw: String, fallback: String, limit: Int) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return fallback }
        if collapsed.count <= limit { return collapsed }
        return String(collapsed.prefix(limit - 1)) + "…"
    }

    private nonisolated static func applyUpdate(
        attributes: DesktopTaskActivityAttributes,
        state: DesktopTaskActivityAttributes.ContentState,
        createIfMissing: Bool
    ) async -> Bool {
        if let existing = Activity<DesktopTaskActivityAttributes>.activities.first(where: { $0.attributes.activityKey == attributes.activityKey }) {
            await existing.update(ActivityContent(state: state, staleDate: nil))
            return true
        }
        guard createIfMissing else { return false }
        do {
            _ = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            return true
        } catch {
            return false
        }
    }

    private nonisolated static func applyEnd(
        activityKey: String,
        state: DesktopTaskActivityAttributes.ContentState,
        immediate: Bool
    ) async {
        let policy: ActivityUIDismissalPolicy = immediate ? .immediate : .after(Date().addingTimeInterval(15))
        for activity in Activity<DesktopTaskActivityAttributes>.activities where activity.attributes.activityKey == activityKey {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: policy)
        }
    }

    private nonisolated static func applyEndAll() async {
        let state = DesktopTaskActivityAttributes.ContentState(status: "cancelled", stepSummary: "已关闭灵动岛跟踪", pendingApprovals: 0)
        for activity in Activity<DesktopTaskActivityAttributes>.activities {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
    }
}
