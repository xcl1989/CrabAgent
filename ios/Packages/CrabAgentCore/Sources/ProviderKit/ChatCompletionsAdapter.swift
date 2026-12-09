import Foundation

/// OpenAI Chat Completions wire format → `ProviderEvent`.
///
/// Completion semantics: a turn is complete only when a chunk with
/// `finish_reason != null` arrives, or a literal `[DONE]` sentinel is seen.
/// EOF without either is an interrupted turn and must not produce
/// executable tool calls.
public struct ChatCompletionsAdapter: Sendable {
    public init() {}

    public func parse(event: SSEParser.Event) -> [ProviderEvent] {
        if event.data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
            return [.turnFinished(finishReason: "done_sentinel")]
        }
        guard let data = event.data.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [.turnError(ProviderError(category: .malformed, hint: "Undecodable chunk"))]
        }
        if let error = json["error"] as? [String: Any] {
            return [.turnError(ChatCompletionsAdapter.mapErrorBody(error))]
        }
        var out: [ProviderEvent] = []
        for choice in json["choices"] as? [[String: Any]] ?? [] {
            let delta = choice["delta"] as? [String: Any] ?? [:]
            if let content = delta["content"] as? String, !content.isEmpty {
                out.append(.textDelta(content))
            }
            // Zhipu and several OpenAI-compatible servers put reasoning in
            // `reasoning_content`; desktop reads the same field.
            if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                out.append(.reasoningDelta(reasoning))
            }
            for (i, call) in (delta["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                let fn = call["function"] as? [String: Any] ?? [:]
                out.append(.toolCallDelta(ToolCallFragment(
                    index: (call["index"] as? Int) ?? i,
                    id: call["id"] as? String,
                    name: fn["name"] as? String,
                    argumentsDelta: fn["arguments"] as? String ?? ""
                )))
            }
            if let finish = choice["finish_reason"] as? String {
                out.append(.turnFinished(finishReason: finish))
            }
        }
        if let usage = json["usage"] as? [String: Any] {
            out.append(.usage(TokenUsage(
                input: usage["prompt_tokens"] as? Int,
                output: usage["completion_tokens"] as? Int,
                reasoning: (usage["completion_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int,
                reported: true
            )))
        }
        return out
    }

    /// HTTP-level error. The body is inspected only for a stable code and a
    /// short message; it is never forwarded verbatim.
    public static func mapHTTPError(status: Int, body: Data, headers: [String: String]) -> ProviderError {
        var hint = ""
        var code: String?
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let err = json["error"] as? [String: Any] {
            code = err["code"] as? String ?? err["type"] as? String
            if let message = err["message"] as? String {
                hint = String(message.prefix(200))
            }
        }
        let requestID = headers["x-request-id"] ?? headers["X-Request-Id"]
        var retryAfter: TimeInterval?
        if let ra = headers["retry-after"] ?? headers["Retry-After"], let seconds = TimeInterval(ra) {
            retryAfter = seconds
        }
        var error = ProviderError.from(status: status, requestID: requestID, retryAfter: retryAfter, hint: hint)
        // Zhipu returns 429 for quota exhaustion with a distinct code; treat
        // it as billing so the UI does not suggest "retry later".
        if status == 429, let code, code.contains("1113") || code.lowercased().contains("insufficient") {
            error = ProviderError(category: .billing, status: status, requestID: requestID, retryAfter: retryAfter, hint: hint)
        } else if (status == 400 || status == 422), Self.isContextLengthSignal(code: code, message: hint) {
            error = ProviderError(category: .contextLength, status: status, requestID: requestID, retryAfter: retryAfter, hint: hint)
        }
        return error
    }

    static func mapErrorBody(_ error: [String: Any]) -> ProviderError {
        let code = (error["code"] as? String) ?? (error["type"] as? String) ?? ""
        let message = (error["message"] as? String) ?? ""
        let category: ProviderError.Category
        if Self.isContextLengthSignal(code: code, message: message) {
            category = .contextLength
        } else {
            switch code.lowercased() {
            case let c where c.contains("rate") || c.contains("429"): category = .rateLimit
            case let c where c.contains("insufficient") || c.contains("billing") || c.contains("quota"): category = .billing
            case let c where c.contains("auth") || c.contains("api_key") || c.contains("401"): category = .authentication
            default: category = .malformed
            }
        }
        return ProviderError(category: category, status: error["status"] as? Int, hint: String(message.prefix(200)))
    }

    private static func isContextLengthSignal(code: String?, message: String) -> Bool {
        let c = (code ?? "").lowercased()
        if c.contains("context_length") || c.contains("context") || c.contains("413") || c == "1261" {
            return true
        }
        let m = message.lowercased()
        return m.contains("context_length")
            || m.contains("context length")
            || m.contains("maximum context")
            || m.contains("prompt is too long")
            || m.contains("too many tokens")
            || m.contains("token limit")
            || m.contains("exceeds the context")
            || m.contains("input is too long")
    }

    /// Build the request body. `reasoningEffort` is forwarded only when the
    /// catalog says this provider supports it (zhipu hides reasoning on
    /// low/medium — see AGENTS.md); callers pass nil otherwise.
    public static func requestBody(
        model: String, messages: [[String: Any]], tools: [[String: Any]]?,
        stream: Bool = true, reasoningEffort: String? = nil, maxTokens: Int? = nil
    ) -> [String: Any] {
        let sanitizedMessages: [[String: Any]] = messages.map { msg in
            guard msg["_anthropic_thinking_blocks"] != nil else { return msg }
            var copy = msg
            copy.removeValue(forKey: "_anthropic_thinking_blocks")
            return copy
        }
        var body: [String: Any] = ["model": model, "messages": sanitizedMessages, "stream": stream]
        if let tools, !tools.isEmpty { body["tools"] = tools; body["tool_choice"] = "auto" }
        if let reasoningEffort { body["reasoning_effort"] = reasoningEffort }
        if let maxTokens { body["max_tokens"] = maxTokens }
        if stream { body["stream_options"] = ["include_usage": true] }
        return body
    }
}
