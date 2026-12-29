import Foundation
import UIKit
import UserNotifications

/// Forwards notification taps to `SuggestionCenter`. The system calls
/// `didReceive` on the main thread; we never act on the content here, only
/// hand the id over so the UI decides what to open.
///
/// Deliberately *not* an AppDelegate and not main-actor-isolated as a
/// whole: the delegate conformance must stay nonisolated under Swift 6, so
/// the hop to the main actor happens explicitly inside the callback.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// Set while the app is launched by a tap, before the center exists.
    nonisolated(unsafe) static var pendingSuggestionID: String?
    /// Weak reference to a main-actor object; only ever dereferenced on the
    /// main actor (inside `assumeIsolated`), hence `nonisolated(unsafe)`.
    nonisolated(unsafe) private weak var center: SuggestionCenter?

    @MainActor func attach(_ center: SuggestionCenter) {
        self.center = center
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let desktopURLString = userInfo["desktopURL"] as? String
        let id = userInfo["suggestionID"] as? String
        let target = self.center
        completionHandler()
        if let desktopURLString, let url = URL(string: desktopURLString) {
            _Concurrency.Task { @MainActor in
                _ = DesktopLinkInbox.handle(url: url)
            }
            return
        }
        guard let id else { return }
        _Concurrency.Task { @MainActor in
            if let target { target.handleTap(suggestionID: id) }
            else { Self.pendingSuggestionID = id }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show even in the foreground: a reminder silently swallowed while
        // the user is in the app defeats the point.
        completionHandler([.banner, .sound])
    }
}
