import Foundation

/// Anthropic Messages API (`/v1/messages`) streaming & non-streaming adapter
/// (upgrade design Phase 1.5). Translates OpenAI-shaped turn requests into
/// Anthropic wire format and converts SSE events back into `ProviderEvent` so
/// `RunCoordinator` stays completely protocol-agnostic.
public struct AnthropicAdapter: Sendable {
    public static let apiVersion = "2023-06-01"

    /// Stateful per-stream block tracker (Anthropic sends tool_use `id` and
    /// `name` in `content_block_start`, then arguments in `input_json_delta`).
    public struct StreamState: Sendable {
        private struct ActiveThinking: Sendable {
            var thinking = ""
            var signature = ""
        }

        private var inputTokens: Int?
        private var outputTokens: Int?
        private var toolIndices: [Int: Int] = [:] // anthropic block index → tool call index
        private var thinkingBlocks: [Int: ActiveThinking] = [:]
        private var nextToolIndex = 0

        public init() {}

        public mutating func parse(event: SSEParser.Event) -> [ProviderEvent] {
            guard let data = event.data.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return []
            }
            let type = (json["type"] as? String) ?? event.event ?? ""
            switch type {
            case "message_start":
                if let message = json["message"] as? [String: Any],
                   let usage = message["usage"] as? [String: Any] {
                    inputTokens = usage["input_tokens"] as? Int
                }
                return []

            case "content_block_start":
                let blockIndex = (json["index"] as? Int) ?? 0
                if let block = json["content_block"] as? [String: Any],
                   let blockType = block["type"] as? String {
                    switch blockType {
                    case "tool_use":
                        let toolIndex = nextToolIndex
                        nextToolIndex += 1
                        toolIndices[blockIndex] = toolIndex
                        return [.toolCallDelta(ToolCallFragment(
                            index: toolIndex,
                            id: block["id"] as? String,
                            name: block["name"] as? String,
                            argumentsDelta: ""
                        ))]
                    case "thinking":
                        let initialThinking = (block["thinking"] as? String) ?? ""
                        let initialSignature = (block["signature"] as? String) ?? ""
                        thinkingBlocks[blockIndex] = ActiveThinking(thinking: initialThinking, signature: initialSignature)
                        return initialThinking.isEmpty ? [] : [.reasoningDelta(initialThinking)]
                    case "redacted_thinking":
                        if let opaque = block["data"] as? String, !opaque.isEmpty {
                            return [.thinkingBlock(ThinkingBlock(kind: .redactedThinking, data: opaque))]
                        }
                    default:
                        break
                    }
                }
                return []

            case "content_block_delta":
                let blockIndex = (json["index"] as? Int) ?? 0
                guard let delta = json["delta"] as? [String: Any],
                      let deltaType = delta["type"] as? String else { return [] }
                switch deltaType {
                case "text_delta":
                    if let text = delta["text"] as? String, !text.isEmpty {
                        return [.textDelta(text)]
                    }
                case "thinking_delta":
                    if let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                        thinkingBlocks[blockIndex, default: ActiveThinking()].thinking += thinking
                        return [.reasoningDelta(thinking)]
                    }
                case "signature_delta":
                    if let sig = delta["signature"] as? String, !sig.isEmpty {
                        thinkingBlocks[blockIndex, default: ActiveThinking()].signature += sig
                    }
                case "input_json_delta":
                    if let partial = delta["partial_json"] as? String,
                       let toolIndex = toolIndices[blockIndex] {
                        return [.toolCallDelta(ToolCallFragment(
                            index: toolIndex, id: nil, name: nil, argumentsDelta: partial
                        ))]
                    }
                default:
                    break
                }
                return []

            case "content_block_stop":
                let blockIndex = (json["index"] as? Int) ?? 0
                if let finished = thinkingBlocks.removeValue(forKey: blockIndex),
                   !finished.signature.isEmpty || !finished.thinking.isEmpty {
                    return [.thinkingBlock(ThinkingBlock(
                        kind: .thinking,
                        thinking: finished.thinking,
                        signature: finished.signature.isEmpty ? nil : finished.signature
                    ))]
                }
                return []

            case "message_delta":
                var out: [ProviderEvent] = []
                if let usage = json["usage"] as? [String: Any] {
                    if let outTok = usage["output_tokens"] as? Int { outputTokens = outTok }
                    out.append(.usage(TokenUsage(
                        input: inputTokens, output: outputTokens, reasoning: nil, reported: true
                    )))
                }
                if let delta = json["delta"] as? [String: Any],
                   let reason = delta["stop_reason"] as? String {
                    out.append(.turnFinished(finishReason: reason))
                }
                return out

            case "message_stop":
                return [.turnFinished(finishReason: "message_stop")]

            case "error":
                if let err = json["error"] as? [String: Any] {
                    return [.turnError(ChatCompletionsAdapter.mapErrorBody(err))]
                }
                return [.turnError(ProviderError(category: .malformed, hint: "Anthropic stream error"))]

            default:
                return []
            }
        }
    }

    /// Convert OpenAI-shaped turn request (`messages` + `tools`) to Anthropic
    /// `/v1/messages` JSON body.
    public static func requestBody(
        model: String,
        messages: [[String: Any]],
        tools: [[String: Any]]?,
        stream: Bool = true,
        maxTokens: Int = 4096,
        reasoningEffort: String? = nil
    ) -> [String: Any] {
        var systemParts: [String] = []
        var converted: [[String: Any]] = []

        for msg in messages {
            let role = (msg["role"] as? String) ?? "user"
            if role == "system" {
                if let text = msg["content"] as? String, !text.isEmpty {
                    systemParts.append(text)
                }
                continue
            }
            if role == "tool" {
                let toolUseID = (msg["tool_call_id"] as? String) ?? ""
                let text = (msg["content"] as? String) ?? ""
                let block: [String: Any] = [
                    "type": "tool_result",
                    "tool_use_id": toolUseID,
                    "content": text,
                ]
                // Merge consecutive tool results into one user turn (Anthropic requirement).
                if let last = converted.last, (last["role"] as? String) == "user",
                   var blocks = last["content"] as? [[String: Any]],
                   blocks.first?["type"] as? String == "tool_result" {
                    blocks.append(block)
                    converted[converted.count - 1]["content"] = blocks
                } else {
                    converted.append(["role": "user", "content": [block]])
                }
                continue
            }

            if role == "assistant" {
                var blocks: [[String: Any]] = []
                if let thinkingBlocks = msg["_anthropic_thinking_blocks"] as? [[String: Any]] {
                    for tb in thinkingBlocks {
                        guard let kind = tb["type"] as? String else { continue }
                        if kind == "thinking", let sig = tb["signature"] as? String, !sig.isEmpty {
                            blocks.append([
                                "type": "thinking",
                                "thinking": (tb["thinking"] as? String) ?? "",
                                "signature": sig,
                            ])
                        } else if kind == "redacted_thinking", let opaque = tb["data"] as? String, !opaque.isEmpty {
                            blocks.append([
                                "type": "redacted_thinking",
                                "data": opaque,
                            ])
                        }
                    }
                }
                if let text = msg["content"] as? String, !text.isEmpty {
                    blocks.append(["type": "text", "text": text])
                }
                if let calls = msg["tool_calls"] as? [[String: Any]] {
                    for call in calls {
                        let fn = call["function"] as? [String: Any] ?? [:]
                        let argsStr = (fn["arguments"] as? String) ?? "{}"
                        let input = (try? JSONSerialization.jsonObject(with: Data(argsStr.utf8)) as? [String: Any]) ?? [:]
                        blocks.append([
                            "type": "tool_use",
                            "id": (call["id"] as? String) ?? UUID().uuidString,
                            "name": (fn["name"] as? String) ?? "",
                            "input": input,
                        ])
                    }
                }
                if !blocks.isEmpty {
                    converted.append(["role": "assistant", "content": blocks])
                }
                continue
            }

            // User turn: plain string or multimodal array
            if let text = msg["content"] as? String {
                converted.append(["role": "user", "content": text])
            } else if let parts = msg["content"] as? [[String: Any]] {
                var blocks: [[String: Any]] = []
                for part in parts {
                    let pType = part["type"] as? String
                    if pType == "text", let text = part["text"] as? String {
                        blocks.append(["type": "text", "text": text])
                    } else if pType == "image_url",
                              let img = part["image_url"] as? [String: Any],
                              let url = img["url"] as? String,
                              let parsed = parseDataURL(url) {
                        blocks.append([
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": parsed.mimeType,
                                "data": parsed.base64,
                            ],
                        ])
                    }
                }
                converted.append(["role": "user", "content": blocks])
            }
        }

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "messages": converted,
            "stream": stream,
        ]
        if !systemParts.isEmpty {
            body["system"] = systemParts.joined(separator: "\n\n")
        }
        if let tools, !tools.isEmpty {
            let anthropicTools: [[String: Any]] = tools.compactMap { tool in
                guard let fn = tool["function"] as? [String: Any],
                      let name = fn["name"] as? String else { return nil }
                var out: [String: Any] = [
                    "name": name,
                    "input_schema": fn["parameters"] ?? ["type": "object", "properties": [:]],
                ]
                if let desc = fn["description"] as? String { out["description"] = desc }
                return out
            }
            if !anthropicTools.isEmpty { body["tools"] = anthropicTools }
        }
        if let effort = reasoningEffort {
            let budget: Int = switch effort {
            case "low": 2048
            case "high": 8192
            default: 4096
            }
            body["thinking"] = ["type": "enabled", "budget_tokens": budget]
            if maxTokens <= budget { body["max_tokens"] = budget + 2048 }
        }
        return body
    }

    private static func parseDataURL(_ url: String) -> (mimeType: String, base64: String)? {
        guard url.hasPrefix("data:"), let comma = url.firstIndex(of: ",") else { return nil }
        let header = url[url.index(url.startIndex, offsetBy: 5)..<comma]
        let mime = header.split(separator: ";").first.map(String.init) ?? "image/jpeg"
        let b64 = String(url[url.index(after: comma)...])
        guard !b64.isEmpty else { return nil }
        return (mime, b64)
    }
}

/// `URLSession` streaming transport for Anthropic `/v1/messages`.
public struct AnthropicHTTPTransport: RunCoordinatorTransport, @unchecked Sendable {
    public let config: HTTPTransport.Config
    private let session: URLSession

    public init(config: HTTPTransport.Config, session: URLSession? = nil) {
        self.config = config
        self.session = session ?? ProviderSessionPool.shared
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
                    var adapter = AnthropicAdapter.StreamState()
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
        if !url.path.hasSuffix("/messages") { url.append(path: "messages") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = config.timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue(AnthropicAdapter.apiVersion, forHTTPHeaderField: "anthropic-version")
        for (k, v) in config.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let messages = request.messages.map { $0.anyValue as! [String: Any] }
        let tools = request.tools.map { $0.anyValue as! [String: Any] }
        let body = AnthropicAdapter.requestBody(
            model: config.model, messages: messages, tools: tools.isEmpty ? nil : tools,
            stream: true, reasoningEffort: config.reasoningEffort
        )
        req.httpBody = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return req
    }
}

/// Non-streaming Anthropic transport for side passes (digests, summaries, extraction).
public struct AnthropicTextTransport: TextCompletionTransport, @unchecked Sendable {
    public let config: HTTPTextTransport.Config
    private let session: URLSession

    public init(config: HTTPTextTransport.Config, session: URLSession? = nil) {
        self.config = config
        self.session = session ?? ProviderSessionPool.shared
    }

    public func complete(_ request: TextCompletionRequest) async throws -> String {
        var url = config.baseURL
        if !url.path.hasSuffix("/messages") { url.append(path: "messages") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = config.timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue(AnthropicAdapter.apiVersion, forHTTPHeaderField: "anthropic-version")
        for (k, v) in config.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let body = AnthropicAdapter.requestBody(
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
              let content = json["content"] as? [[String: Any]] else {
            throw ProviderError(category: .malformed, hint: "Anthropic response had no content array")
        }
        let text = content.compactMap { $0["type"] as? String == "text" ? ($0["text"] as? String) : nil }.joined()
        return text
    }
}
