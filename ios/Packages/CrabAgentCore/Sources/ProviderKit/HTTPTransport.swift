import Foundation

/// Shared ephemeral `URLSession` pool that preserves HTTP/2 and TLS session
/// reuse across turns while refusing cross-origin redirects so API keys and
/// bearer tokens can never be forwarded to a different host.
public enum ProviderSessionPool: Sendable {
    private final class SameOriginRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let original = task.originalRequest?.url,
                  let target = request.url,
                  original.scheme?.lowercased() == target.scheme?.lowercased(),
                  original.host?.lowercased() == target.host?.lowercased(),
                  original.port == target.port else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private static let redirectDelegate = SameOriginRedirectDelegate()

    public static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = nil
        return URLSession(configuration: configuration, delegate: redirectDelegate, delegateQueue: nil)
    }()
}

/// `URLSession`-backed transport for OpenAI-compatible Chat Completions.
///
/// Streaming contract (design §4.1): bytes are fed to `SSEParser` as they
/// arrive; `ChatCompletionsAdapter` turns events into `ProviderEvent`s. The
/// stream finishes when the server closes it — EOF alone is never a
/// completion; the coordinator decides based on whether it saw a terminal
/// frame. Only HTTPS; redirects are refused so an Authorization header can
/// never be forwarded to a different origin.
public struct HTTPTransport: RunCoordinatorTransport, @unchecked Sendable {
    public struct Config: Sendable {
        public var baseURL: URL
        public var apiKey: String
        public var model: String
        public var reasoningEffort: String?
        public var extraHeaders: [String: String]
        public var timeout: TimeInterval

        public init(
            baseURL: URL, apiKey: String, model: String, reasoningEffort: String? = nil,
            extraHeaders: [String: String] = [:], timeout: TimeInterval = 120
        ) {
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.model = model
            self.reasoningEffort = reasoningEffort
            self.extraHeaders = extraHeaders
            self.timeout = timeout
        }
    }

    public let config: Config
    private let session: URLSession

    public init(config: Config, session: URLSession? = nil) {
        self.config = config
        self.session = session ?? ProviderSessionPool.shared
    }

    /// Identity headers. OpenCode Go requires a stable per-conversation
    /// `x-opencode-session`; the User-Agent is always our own (never a
    /// spoofed official client — see design §3.2).
    public static func extraHeaders(catalogType: String, conversationID: String, version: String = "0.1") -> [String: String] {
        var headers = ["User-Agent": "CrabAgent-iOS/\(version)"]
        if catalogType == "opencode-go" {
            headers["x-opencode-session"] = conversationID
        }
        return headers
    }

    public func stream(request: RunCoordinatorTurnRequest) -> AsyncThrowingStream<ProviderEvent, any Error> {
        let urlRequest = makeRequest(request)
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: urlRequest)
                    guard let http = response as? HTTPURLResponse else {
                        throw URLError(.badServerResponse)
                    }
                    if !(200...299).contains(http.statusCode) {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 8_192 { break }
                        }
                        let headers = Dictionary(uniqueKeysWithValues: http.allHeaderFields.map { ("\($0.key as? String ?? "")", "\($0.value)") })
                        continuation.yield(.turnError(ChatCompletionsAdapter.mapHTTPError(status: http.statusCode, body: data, headers: headers)))
                        continuation.finish()
                        return
                    }
                    let adapter = ChatCompletionsAdapter()
                    try await SSEParser.streamEvents(from: bytes) { event in
                        for providerEvent in adapter.parse(event: event) {
                            continuation.yield(providerEvent)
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

    private func makeRequest(_ request: RunCoordinatorTurnRequest) -> URLRequest {
        var url = config.baseURL
        if !url.path.hasSuffix("/chat/completions") {
            url.append(path: "chat/completions")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = config.timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        for (k, v) in config.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let messages = request.messages.map { $0.anyValue as! [String: Any] }
        let tools = request.tools.map { $0.anyValue as! [String: Any] }
        let body = ChatCompletionsAdapter.requestBody(
            model: config.model, messages: messages, tools: tools.isEmpty ? nil : tools,
            reasoningEffort: config.reasoningEffort
        )
        req.httpBody = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return req
    }
}

/// Minimal Sendable JSON value shared by transport and coordinator so turn
/// requests can cross actor boundaries without `Any`.
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var anyValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return i
        case .double(let d): return d
        case .string(let s): return s
        case .array(let a): return a.map(\.anyValue)
        case .object(let o): return o.mapValues(\.anyValue)
        }
    }

}

/// Transport-level request shape; ProviderKit does not depend on AgentCore.
public struct RunCoordinatorTurnRequest: Sendable {
    public let runID: String
    public let turnID: String
    public let messages: [JSONValue]
    public let tools: [JSONValue]
    public init(runID: String, turnID: String, messages: [JSONValue], tools: [JSONValue] = []) {
        self.runID = runID
        self.turnID = turnID
        self.messages = messages
        self.tools = tools
    }
}

public protocol RunCoordinatorTransport: Sendable {
    func stream(request: RunCoordinatorTurnRequest) -> AsyncThrowingStream<ProviderEvent, any Error>
}
