import Foundation

/// Non-streaming "text in, text out" request. Used by side passes that do
/// not need tool calls or streaming (memory extraction, summaries).
public struct TextCompletionRequest: Sendable, Equatable {
    public let systemPrompt: String
    public let userPrompt: String
    public let maxTokens: Int
    public init(systemPrompt: String, userPrompt: String, maxTokens: Int = 800) {
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.maxTokens = maxTokens
    }
}

/// Minimal transport for one-shot completions. Separate from
/// `RunCoordinatorTransport` so side passes never grow tool/stream
/// machinery, and so tests can script them with a closure.
public protocol TextCompletionTransport: Sendable {
    func complete(_ request: TextCompletionRequest) async throws -> String
}

/// `URLSession`-backed non-streaming Chat Completions call. Same auth and
/// error mapping as the streaming transport; `stream: false` so the
/// server returns one JSON body.
public struct HTTPTextTransport: TextCompletionTransport, @unchecked Sendable {
    public struct Config: Sendable {
        public var baseURL: URL
        public var apiKey: String
        public var model: String
        public var extraHeaders: [String: String]
        public var timeout: TimeInterval
        public init(baseURL: URL, apiKey: String, model: String, extraHeaders: [String: String] = [:], timeout: TimeInterval = 60) {
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.model = model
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

    public func complete(_ request: TextCompletionRequest) async throws -> String {
        var url = config.baseURL
        if !url.path.hasSuffix("/chat/completions") { url.append(path: "chat/completions") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = config.timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        for (k, v) in config.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let body = ChatCompletionsAdapter.requestBody(
            model: config.model,
            messages: [
                ["role": "system", "content": request.systemPrompt],
                ["role": "user", "content": request.userPrompt],
            ],
            tools: nil, stream: false, maxTokens: request.maxTokens
        )
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(http.statusCode) else {
            let headers = Dictionary(uniqueKeysWithValues: http.allHeaderFields.map { ("\($0.key as? String ?? "")", "\($0.value)") })
            throw ChatCompletionsAdapter.mapHTTPError(status: http.statusCode, body: data, headers: headers)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ProviderError(category: .malformed, hint: "Non-streaming response had no message.content")
        }
        return content
    }
}

/// Composes two `TextCompletionTransport` instances: tries `primary` first,
/// and seamlessly falls back to `fallback` when `primary` throws or returns
/// empty text (used to pair Apple on-device FoundationModels with cloud LLMs).
public struct FallbackTextTransport: TextCompletionTransport, Sendable {
    public let primary: any TextCompletionTransport
    public let fallback: any TextCompletionTransport

    public init(primary: any TextCompletionTransport, fallback: any TextCompletionTransport) {
        self.primary = primary
        self.fallback = fallback
    }

    public func complete(_ request: TextCompletionRequest) async throws -> String {
        do {
            let reply = try await primary.complete(request)
            if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return reply
            }
        } catch {
            // Fall through to secondary transport.
        }
        return try await fallback.complete(request)
    }
}
