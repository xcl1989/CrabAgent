import Foundation

/// Opaque thinking block (e.g. Anthropic `thinking` with `signature`, or
/// `redacted_thinking` with `data`) that must be echoed back verbatim before
/// `tool_use` blocks on subsequent turns in the same tool loop.
public struct ThinkingBlock: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case thinking
        case redactedThinking = "redacted_thinking"
    }

    public let kind: Kind
    public let thinking: String?
    public let signature: String?
    public let data: String?

    public init(kind: Kind, thinking: String? = nil, signature: String? = nil, data: String? = nil) {
        self.kind = kind
        self.thinking = thinking
        self.signature = signature
        self.data = data
    }
}

/// Normalized provider events. Every adapter, regardless of wire protocol,
/// emits these; the run coordinator never sees raw SSE or Responses JSON.
public enum ProviderEvent: Sendable, Equatable {
    case textDelta(String)
    case reasoningDelta(String)
    case thinkingBlock(ThinkingBlock)
    /// Fragment of a tool call. `index` and `id` may be nil depending on the
    /// protocol; the assembler reconciles them (see `ToolCallAssembler`).
    case toolCallDelta(ToolCallFragment)
    case usage(TokenUsage)
    /// Protocol-defined completion boundary for a turn.
    case turnFinished(finishReason: String?)
    case turnError(ProviderError)

    public var isTerminal: Bool {
        switch self {
        case .turnFinished, .turnError: return true
        default: return false
        }
    }
}

public struct ToolCallFragment: Sendable, Equatable {
    public var index: Int?
    public var id: String?
    public var name: String?
    public var argumentsDelta: String

    public init(index: Int? = nil, id: String? = nil, name: String? = nil, argumentsDelta: String = "") {
        self.index = index
        self.id = id
        self.name = name
        self.argumentsDelta = argumentsDelta
    }
}

public struct TokenUsage: Sendable, Equatable, Codable {
    public var input: Int?
    public var output: Int?
    public var reasoning: Int?
    /// Providers that omit usage must surface "unknown", never zero.
    public var reported: Bool

    public init(input: Int? = nil, output: Int? = nil, reasoning: Int? = nil, reported: Bool = false) {
        self.input = input
        self.output = output
        self.reasoning = reasoning
        self.reported = reported
    }
}

/// Error classification shared by every adapter. The raw body is never
/// carried; only a category, an optional request id and a safe hint.
public struct ProviderError: Sendable, Equatable, Codable {
    public enum Category: String, Sendable, Codable {
        case authentication
        case permission
        case rateLimit
        case contextLength
        case invalidRequest
        case billing
        case network
        case server
        case malformed
        case cancelled
    }

    public let category: Category
    public let status: Int?
    public let requestID: String?
    public let retryAfter: TimeInterval?
    /// Provider-supplied message, truncated and stripped of secrets by the
    /// adapter. Safe to show in UI.
    public let hint: String

    public init(category: Category, status: Int? = nil, requestID: String? = nil, retryAfter: TimeInterval? = nil, hint: String = "") {
        self.category = category
        self.status = status
        self.requestID = requestID
        self.retryAfter = retryAfter
        self.hint = hint
    }

    public static func from(status: Int, requestID: String? = nil, retryAfter: TimeInterval? = nil, hint: String = "") -> ProviderError {
        let category: Category
        switch status {
        case 401: category = .authentication
        case 403: category = .permission
        case 404, 400, 422: category = .invalidRequest
        case 402: category = .billing
        case 408: category = .network
        case 413, 429:
            category = status == 429 ? .rateLimit : .contextLength
        case 500...599: category = .server
        default: category = .invalidRequest
        }
        return ProviderError(category: category, status: status, requestID: requestID, retryAfter: retryAfter, hint: hint)
    }

    /// Only errors that provably did not enter execution and have not
    /// produced a valid frame may be auto-retried (design §4.1).
    public var isAutoRetryable: Bool {
        switch category {
        case .rateLimit, .server, .network: return true
        default: return false
        }
    }
}

/// `ProviderError` travels inside `.turnError` events for the streaming
/// path; the non-streaming text transport throws it directly, so it must
/// also be an `Error`.
extension ProviderError: Error {}
