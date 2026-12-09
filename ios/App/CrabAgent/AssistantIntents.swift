import AgentCore
import AppIntents
import Foundation

/// Where a Siri-delivered request waits until the UI can consume it.
///
/// `AppIntent.perform` may run before or after SwiftUI has built the view
/// tree (cold start vs. foreground), so the hand-off is a plain static
/// box that both sides poll/observe. `nonisolated(unsafe)` is fine: one
/// writer (the intent), one reader (RootView), both on the main actor
/// in practice; the box is only ever a single pending value.
enum AssistantInbox: Sendable {
    static let didReceive = Notification.Name("com.crabagent.ios.assistantInbox.didReceive")
    nonisolated(unsafe) static var pending: Pending?
    nonisolated(unsafe) static var revision = 0

    struct Pending: Equatable, Sendable {
        var request: String?
        /// Monotonic so the same sentence twice still triggers a send.
        var token: Int
    }

    static func submit(_ request: String?) {
        revision &+= 1
        pending = .init(request: request, token: revision)
        NotificationCenter.default.post(name: didReceive, object: nil)
    }

    /// `crabagent://assistant` or `crabagent://assistant?text=…`. Called
    /// from `onOpenURL` (Shortcuts "Open URL", widget taps).
    static func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "assistant" else { return false }
        let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "text" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        submit((text?.isEmpty ?? true) ? nil : text)
        return true
    }

    static func take() -> Pending? {
        defer { pending = nil }
        return pending
    }
}

/// "Hey Siri, let CrabAgent <do something>" — the whole sentence after
/// the app name is handed to the assistant as the user's message.
///
/// Runs in the foreground on purpose: understanding the request needs the
/// model, which needs the app alive. Write actions still pass through the
/// same approval gate as if the user had typed the sentence.
struct AssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "让助理处理"
    static let description = IntentDescription("把一句话交给 CrabAgent 助理直接处理：查文件、定提醒、分析数据、整理工作。写入类操作仍会向你确认。")
    static let openAppWhenRun = true

    /// Spoken request; everything the user said after the app name, or prompted
    /// interactively by Siri when invoked from a custom-named personal shortcut.
    @Parameter(
        title: "请求",
        description: "你想让助理做的事，用你自己的话说。",
        requestValueDialog: IntentDialog("你想让我做什么？")
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("让助理处理 \(\.$request)")
    }

    func perform() async throws -> some IntentResult {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        AssistantInbox.submit(text.isEmpty ? nil : text)
        return .result()
    }
}

/// "Hey Siri, open CrabAgent" — just the assistant, waiting for you.
struct OpenAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "打开助理"
    static let description = IntentDescription("打开 CrabAgent 助手，可以直接说下一步要做什么。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        AssistantInbox.submit(nil)
        return .result()
    }
}

/// Phrases must contain the app name (App Shortcuts rule). Chinese first
/// since that is the product language; English so the shortcut is usable
/// with Siri set to English too.
struct CrabShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AssistantIntent(),
            phrases: [
                "让\(.applicationName)处理",
                "让\(.applicationName)帮我",
                "问\(.applicationName)",
                "用\(.applicationName)查",
                "Ask \(.applicationName)",
                "Have \(.applicationName) handle",
            ],
            shortTitle: "让助理处理",
            systemImageName: "bubble.left.and.text.bubble.right"
        )
        AppShortcut(
            intent: OpenAssistantIntent(),
            phrases: ["打开\(.applicationName)", "Open \(.applicationName)"],
            shortTitle: "打开助理",
            systemImageName: "sparkles"
        )
    }
}


/// `crabagent://pair?code=…` (a scanned QR opened via URL),
/// `crabagent://task/<id>?request=…&desktop=…` / `crabagent://task?id=…&request=…`
/// and `crabagent://request/<key>?desktop=…` (notification taps).
enum DesktopLinkInbox: Sendable {
    static let didReceive = Notification.Name("com.crabagent.ios.desktopLinkInbox.didReceive")
    nonisolated(unsafe) static var pending: Pending?
    nonisolated(unsafe) static var pendingPair: Pair?

    struct Pending: Equatable, Sendable {
        var requestKey: String?
        var taskID: Int?
        var desktopHost: String?
        var token: Int
    }
    struct Pair: Equatable, Sendable { var code: String; var servers: [URL] }

    static func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "crabagent" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let pathParts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "pair":
            if let parsed = try? PairingQR.parse(url) {
                pendingPair = .init(code: parsed.code, servers: parsed.servers)
                revision &+= 1
                NotificationCenter.default.post(name: didReceive, object: nil)
            }
            return true
        case "task":
            let idFromPath = pathParts.first.flatMap(Int.init)
            let idFromQuery = items.first(where: { $0.name == "id" })?.value.flatMap(Int.init)
            revision &+= 1
            pending = .init(
                requestKey: items.first(where: { $0.name == "request" })?.value,
                taskID: idFromPath ?? idFromQuery,
                desktopHost: items.first(where: { $0.name == "desktop" })?.value,
                token: revision
            )
            NotificationCenter.default.post(name: didReceive, object: nil)
            return true
        case "request":
            let key = pathParts.first ?? items.first(where: { $0.name == "key" || $0.name == "request" })?.value
            revision &+= 1
            pending = .init(
                requestKey: key,
                taskID: items.first(where: { $0.name == "task" || $0.name == "id" })?.value.flatMap(Int.init),
                desktopHost: items.first(where: { $0.name == "desktop" })?.value,
                token: revision
            )
            NotificationCenter.default.post(name: didReceive, object: nil)
            return true
        case "desktop":
            revision &+= 1
            pending = .init(
                requestKey: nil,
                taskID: nil,
                desktopHost: items.first(where: { $0.name == "desktop" })?.value,
                token: revision
            )
            NotificationCenter.default.post(name: didReceive, object: nil)
            return true
        default:
            return false
        }
    }

    static func take() -> Pending? { defer { pending = nil }; return pending }
    static func takePair() -> Pair? { defer { pendingPair = nil }; return pendingPair }

    /// Bumped on every submission so views can observe.
    nonisolated(unsafe) static var revision = 0
}
