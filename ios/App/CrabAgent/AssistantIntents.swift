import AgentCore
import AppIntents
import Foundation
import ProviderKit
import WidgetKit
import WorkStore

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

/// Silent Shortcuts bridge (`openAppWhenRun = false`): takes text from ANY
/// iOS Shortcut (e.g. clipboard, Safari article, Mail/Notes text, screenshot
/// OCR) and returns CrabAgent's concise summary or answer directly to the
/// Shortcut pipeline without launching the app UI.
struct QuickProcessTextIntent: AppIntent {
    static let title: LocalizedStringResource = "用助理整理文本"
    static let description = IntentDescription("无需打开 App，在快捷指令中直接把一段文本交给 CrabAgent 总结、提取待办或翻译，并返回结果文本。")
    static let openAppWhenRun = false

    @Parameter(
        title: "文本内容",
        description: "要处理的文本，可从剪贴板、网页或截屏文字传入。"
    )
    var text: String

    @Parameter(
        title: "处理要求",
        description: "例如：提炼3条要点、翻译成中文、提取待办事项。",
        default: "用简体中文提炼核心要点和需要跟进的事项，简明扼要。"
    )
    var instruction: String

    static var parameterSummary: some ParameterSummary {
        Summary("让助理按 \(\.$instruction) 处理 \(\.$text)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let msg = "没有收到可处理的文本内容。"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        guard let transport = Self.makeStandaloneTransport() else {
            let msg = "尚未在 CrabAgent 中配置可用的聊天模型或 API Key。"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        let cleanInst = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = cleanInst.isEmpty ? "用简体中文提炼核心要点和需要跟进的事项。" : cleanInst
        let bounded = trimmed.count > 12_000 ? String(trimmed.prefix(12_000)) + "\n…[已截断]" : trimmed
        let req = TextCompletionRequest(
            systemPrompt: "你是用户的 iPhone 随身个人助理。请严格按要求处理用户提供的文本，直接输出结果，不要多余寒暄。",
            userPrompt: "处理要求：\(prompt)\n\n原文内容：\n\(bounded)",
            maxTokens: 900
        )
        do {
            let reply = try await transport.complete(req).trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = reply.isEmpty ? "模型未返回结果。" : reply
            return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
        } catch {
            let msg = "处理失败：\(error.localizedDescription)"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
    }

    private static func makeStandaloneTransport() -> (any TextCompletionTransport)? {
        let container = AppContainer()
        let providers = ProviderStore(directory: container.supportDirectory)
        let catalogURL = Bundle.main.url(forResource: "catalog", withExtension: "json")
        let catalog = catalogURL.flatMap { try? ProviderCatalog.load(from: $0) } ?? .empty
        guard let instance = providers.defaultInstance,
              let entry = catalog.entry(instance.catalogType),
              let secret = providers.secret(for: instance),
              let baseURL = URL(string: instance.resolvedBaseURL(catalog: catalog)) else {
            return nil
        }
        let cfg = HTTPTextTransport.Config(
            baseURL: baseURL,
            apiKey: secret,
            model: instance.defaultModel,
            extraHeaders: HTTPTransport.extraHeaders(catalogType: instance.catalogType, conversationID: "shortcut-intent")
        )
        if entry.isAnthropic { return AnthropicTextTransport(config: cfg) }
        return HTTPTextTransport(config: cfg)
    }
}

/// Silent todo capture (`openAppWhenRun = false`): saves directly into local
/// WorkStore and refreshes widgets without opening CrabAgent.
struct QuickAddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "快速添加待办"
    static let description = IntentDescription("无需打开 App，直接把一条待办记入 CrabAgent「今天 → 继续处理」。")
    static let openAppWhenRun = false

    @Parameter(
        title: "待办内容",
        requestValueDialog: IntentDialog("要记什么待办？")
    )
    var title: String

    @Parameter(title: "截止时间（可选）")
    var dueAt: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("添加待办 \(\.$title)") {
            \.$dueAt
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            let msg = "待办内容不能为空。"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        let container = AppContainer()
        guard let sqlite = try? SQLiteWorkStore(path: container.workStoreURL.path) else {
            let msg = "本地待办数据库暂不可用。"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        let todo = Todo(title: String(cleanTitle.prefix(120)), dueAt: dueAt, source: .manual)
        _ = try await sqlite.commit(TodoMutations.create(todo))
        let open = (try? await sqlite.read { $0.openTodos() }) ?? []
        var snap = WidgetSnapshotStore.load()
        snap.todos = open.prefix(6).map { .init(id: $0.id, title: $0.title, dueAt: $0.dueAt) }
        snap.updatedAt = Date()
        WidgetSnapshotStore.save(snap)
        WidgetCenter.shared.reloadTimelines(ofKind: "com.crabagent.ios.todos")

        let msg = "已记入待办：\(todo.title)"
        return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
    }
}

/// Silent daily brief query (`openAppWhenRun = false`): reads today's open
/// todos & paired Mac status for Siri or Shortcuts automation.
struct TodayBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "查看今日待办摘要"
    static let description = IntentDescription("无需打开 App，快速播报或返回 CrabAgent 今天的未完成待办与桌面审批状态。")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let container = AppContainer()
        let open: [Todo]
        if let sqlite = try? SQLiteWorkStore(path: container.workStoreURL.path),
           let list = try? await sqlite.read({ $0.openTodos() }) {
            open = list
        } else {
            open = []
        }
        let snap = WidgetSnapshotStore.load()
        var parts: [String] = []
        if open.isEmpty {
            parts.append("今天没有未完成待办。")
        } else {
            let now = Date()
            let overdue = open.filter { ($0.dueAt ?? .distantFuture) < now }.count
            let top = open.prefix(3).map(\.title).joined(separator: "、")
            let overdueNote = overdue > 0 ? "（其中 \(overdue) 项已逾期）" : ""
            parts.append("你有 \(open.count) 项待办\(overdueNote)，优先是：\(top)。")
        }
        if snap.pendingApprovals > 0 {
            parts.append("Mac 桌面端有 \(snap.pendingApprovals) 条待确认审批。")
        } else if snap.openDesktopTasks > 0 {
            parts.append("Mac 桌面端有 \(snap.openDesktopTasks) 个任务正在执行。")
        }
        let summary = parts.joined(separator: "")
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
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
            intent: QuickAddTodoIntent(),
            phrases: [
                "用\(.applicationName)记待办",
                "让\(.applicationName)记一条待办",
                "Add a todo in \(.applicationName)",
            ],
            shortTitle: "快速记待办",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: TodayBriefIntent(),
            phrases: [
                "用\(.applicationName)看今天待办",
                "问\(.applicationName)今天有什么安排",
                "Today's brief in \(.applicationName)",
            ],
            shortTitle: "今日待办摘要",
            systemImageName: "sun.max"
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
/// `crabagent://task/<id>?request=…&session=…&desktop=…` / `crabagent://task?id=…&request=…`,
/// `crabagent://session/<id>?desktop=…`,
/// and `crabagent://request/<key>?session=…&desktop=…` (notification taps).
enum DesktopLinkInbox: Sendable {
    static let didReceive = Notification.Name("com.crabagent.ios.desktopLinkInbox.didReceive")
    nonisolated(unsafe) static var pending: Pending?
    nonisolated(unsafe) static var pendingPair: Pair?

    struct Pending: Equatable, Sendable {
        var requestKey: String?
        var taskID: Int?
        var sessionID: String?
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
                sessionID: items.first(where: { $0.name == "session" || $0.name == "session_id" })?.value,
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
                sessionID: items.first(where: { $0.name == "session" || $0.name == "session_id" })?.value,
                desktopHost: items.first(where: { $0.name == "desktop" })?.value,
                token: revision
            )
            NotificationCenter.default.post(name: didReceive, object: nil)
            return true
        case "session":
            let sid = pathParts.first ?? items.first(where: { $0.name == "id" || $0.name == "session" })?.value
            revision &+= 1
            pending = .init(
                requestKey: nil,
                taskID: nil,
                sessionID: sid,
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
                sessionID: items.first(where: { $0.name == "session" || $0.name == "session_id" })?.value,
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
