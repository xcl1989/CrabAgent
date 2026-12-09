import Foundation

/// Files handed to the app via "用其他应用打开" / "Open in CrabAgent".
///
/// The URL can arrive before SwiftUI has a conversation to import into
/// (cold start), so it waits here until `RootView` is ready. The security-
/// scoped URL stays valid for the process lifetime once received; the
/// importer re-acquires access when it copies the file.
enum OpenInInbox: Sendable {
    static let didReceive = Notification.Name("com.crabagent.ios.openInInbox.didReceive")
    nonisolated(unsafe) static var pending: [URL] = []
    nonisolated(unsafe) static var revision = 0

    /// A `file://` URL the system routed to us. Returns false for any
    /// other scheme so the caller can try other handlers.
    static func handle(url: URL) -> Bool {
        guard url.isFileURL, url.scheme?.lowercased() == "file" else { return false }
        revision &+= 1
        pending.append(url)
        NotificationCenter.default.post(name: didReceive, object: nil)
        return true
    }

    /// Remove and return the oldest URL; nil when nothing is waiting.
    /// Callers must only take once they can actually import, so a URL that
    /// arrives before the UI is ready is never dropped.
    static func takeFirst() -> URL? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }
}
