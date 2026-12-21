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
