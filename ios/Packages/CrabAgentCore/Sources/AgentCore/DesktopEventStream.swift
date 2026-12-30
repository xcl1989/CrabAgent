import Foundation
import ProviderKit

/// Typed SSE events emitted by desktop CrabAgent (`/api/events` and
/// `/api/events/global`, upgrade design Phase 2.2).
public enum DesktopSSEEvent: Sendable, Equatable {
    case connected(running: Bool)
    case thinkingDelta(String)
    case textDelta(String)
    case toolCall(id: String, name: String, summary: String)
    case toolResult(id: String, name: String, ok: Bool, preview: String)
    case subAgentStart(id: String, name: String, displayName: String, task: String)
    case subAgentDone(id: String, name: String)
    case confirmRequest(key: String, title: String, description: String, riskLevel: String)
    case inputRequest(key: String, title: String, question: String)
    case requestResolved(key: String, decision: String)
    case taskUpdated(taskID: Int, status: String, summary: String)
    case messageCreated
    case turnDone
    case error(String)
    case keepalive
}

/// Pure parser turning `SSEParser.Event` into `DesktopSSEEvent` so unit tests
/// can verify every wire shape without a live socket.
public enum DesktopEventParser: Sendable {
    public static func parse(_ event: SSEParser.Event) -> DesktopSSEEvent? {
        let kind = (event.event ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == "keepalive" { return .keepalive }
        guard let data = event.data.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let type = kind.isEmpty ? ((json["type"] as? String) ?? "") : kind
        switch type {
        case "message_created":
            if json["connected"] as? Bool == true {
                return .connected(running: json["running"] as? Bool ?? false)
            }
            return .messageCreated
        case "thinking_delta", "reasoning_delta":
            let text = (json["content"] as? String) ?? (json["delta"] as? String) ?? (json["text"] as? String) ?? ""
            return text.isEmpty ? nil : .thinkingDelta(text)
        case "text_delta":
            let text = (json["content"] as? String) ?? (json["delta"] as? String) ?? (json["text"] as? String) ?? ""
            return text.isEmpty ? nil : .textDelta(text)
        case "tool_call":
            let id = (json["tool_call_id"] as? String) ?? (json["id"] as? String) ?? UUID().uuidString
            let name = (json["name"] as? String) ?? (json["tool_name"] as? String) ?? "tool"
            let summary = (json["summary"] as? String) ?? (json["arguments"] as? String) ?? ""
            return .toolCall(id: id, name: name, summary: String(summary.prefix(200)))
        case "tool_result":
            let id = (json["tool_call_id"] as? String) ?? (json["id"] as? String) ?? ""
            let name = (json["name"] as? String) ?? (json["tool_name"] as? String) ?? "tool"
            let ok = (json["ok"] as? Bool) ?? ((json["is_error"] as? Bool).map { !$0 } ?? true)
            let preview = (json["result"] as? String) ?? (json["output"] as? String) ?? (json["content"] as? String) ?? ""
            return .toolResult(id: id, name: name, ok: ok, preview: String(preview.prefix(300)))
        case "sub_agent_start":
            return .subAgentStart(
                id: (json["sub_agent_id"] as? String) ?? "",
                name: (json["agent_name"] as? String) ?? "",
                displayName: (json["display_name"] as? String) ?? (json["agent_name"] as? String) ?? "子 Agent",
                task: (json["task"] as? String) ?? ""
            )
        case "sub_agent_done", "sub_agent_end":
            return .subAgentDone(
                id: (json["sub_agent_id"] as? String) ?? "",
                name: (json["agent_name"] as? String) ?? ""
            )
        case "tool_confirm_request":
            let key = (json["request_key"] as? String) ?? (json["confirm_id"] as? String) ?? ""
            let title = (json["title"] as? String) ?? (json["tool_name"] as? String) ?? "需要批准"
            let desc = (json["description"] as? String) ?? (json["args_summary"] as? String) ?? (json["command"] as? String) ?? ""
            let risk = (json["risk_level"] as? String) ?? "medium"
            return .confirmRequest(key: key, title: title, description: desc, riskLevel: risk)
        case "user_input_request":
            let key = (json["request_key"] as? String) ?? (json["input_id"] as? String) ?? ""
            let title = (json["title"] as? String) ?? "需要回答"
            let question = (json["question"] as? String) ?? ""
            return .inputRequest(key: key, title: title, question: question)
        case "request_resolved":
            let key = (json["request_key"] as? String) ?? (json["input_id"] as? String) ?? ""
            let decision = (json["decision"] as? String) ?? (json["status"] as? String) ?? ""
            return .requestResolved(key: key, decision: decision)
        case "task_updated", "task_created":
            let taskID = (json["task_id"] as? Int) ?? (json["id"] as? Int) ?? 0
            let status = (json["status"] as? String) ?? ""
            let summary = (json["result_summary"] as? String) ?? (json["summary"] as? String) ?? ""
            return .taskUpdated(taskID: taskID, status: status, summary: summary)
        case "agent_end", "turn_done", "text_done":
            return type == "text_done" ? nil : .turnDone
        case "agent_error", "error":
            let msg = (json["error"] as? String) ?? (json["message"] as? String) ?? "桌面执行出错"
            return .error(msg)
        default:
            return nil
        }
    }
}

/// Live SSE subscriber for a paired desktop. Automatically cancels when the
/// consuming `AsyncThrowingStream` terminates (e.g. view disappears or app
/// enters background).
public struct DesktopEventStream: @unchecked Sendable {
    private static let sharedStreamSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        // Server emits keepalive every 15s (session) / 30s (global). Failing
        // fast after 45s detects half-open TCP sockets after Wi-Fi ↔ 5G switches.
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 60 * 60
        return URLSession(configuration: cfg)
    }()

    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? Self.sharedStreamSession
    }

    public static func resetConnections() {
        sharedStreamSession.reset {}
    }

    public func subscribe(
        serverURL: URL,
        token: String,
        sessionID: String? = nil
    ) -> AsyncThrowingStream<DesktopSSEEvent, any Error> {
        guard let url = Self.streamURL(serverURL: serverURL, token: token, sessionID: sessionID) else {
            return AsyncThrowingStream { $0.finish(throwing: DesktopLinkError.invalidResponse) }
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let session = self.session
        let req = request

        return AsyncThrowingStream { continuation in
            let task = _Concurrency.Task {
                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        throw DesktopLinkError.invalidResponse
                    }
                    if http.statusCode == 401 {
                        throw DesktopLinkError.unauthorized
                    }
                    guard (200...299).contains(http.statusCode) else {
                        throw DesktopLinkError.http(http.statusCode, "SSE 连接失败")
                    }
                    try await SSEParser.streamEvents(from: bytes) { raw in
                        if let parsed = DesktopEventParser.parse(raw) {
                            continuation.yield(parsed)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public static func streamURL(serverURL: URL, token: String, sessionID: String?) -> URL? {
        guard var comps = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else { return nil }
        var prefix = comps.path
        while prefix.hasSuffix("/") { prefix.removeLast() }
        if let sessionID, !sessionID.isEmpty {
            comps.path = prefix + "/api/events"
            comps.queryItems = [
                URLQueryItem(name: "session_id", value: sessionID),
                URLQueryItem(name: "token", value: token),
            ]
        } else {
            comps.path = prefix + "/api/events/global"
            comps.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        return comps.url
    }
}
