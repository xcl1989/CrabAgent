import Foundation

/// Candidate memory mined from a conversation turn, before it becomes a
/// `Memory`. Carries the evidence so the pending inbox can show *why* this
/// was proposed and the user can find the source in 30 seconds (roadmap
/// §2.1 gate).
public struct MemoryCandidate: Sendable, Equatable {
    public let layer: MemoryLayer
    public let key: String
    public let content: String
    /// `.asserted` only for explicit "记住…" instructions; everything the
    /// rules or the model infer is `.pending` until the user confirms.
    public let confidence: Confidence
    /// The user sentence that produced this candidate, verbatim.
    public let evidence: String
    /// `conversationID#seq` of the message the evidence came from.
    public let sourceRef: String
    /// Which pass proposed it: "rule" or "model".
    public let origin: String

    public init(layer: MemoryLayer, key: String, content: String, confidence: Confidence, evidence: String, sourceRef: String, origin: String) {
        self.layer = layer
        self.key = key
        self.content = content
        self.confidence = confidence
        self.evidence = evidence
        self.sourceRef = sourceRef
        self.origin = origin
    }
}

/// Rule-based extraction (roadmap §2.1, rule layer). Pure function over
/// the new messages of one conversation; no I/O, no model.
///
/// Three rules, ordered by precision:
///   1. Explicit instruction — "记住…" / "以后记住…" / "请记住…" → the
///      remainder is written as `asserted` (the user asked for it).
///   2. Self-statement — a sentence starting with 我是/我在/我要/我喜欢/
///      我不/我通常/我用 → `pending` profile/preference candidate.
///   3. Time-bound state — a self-statement that also carries a time
///      expression (这周/下周/周三/月底…) → `pending` state candidate.
///
/// Everything is kept out of the store until the user confirms, except the
/// explicit instruction, which the `MemoryWriter` still gates on its own
/// sensitive-content rule.
public enum MemoryExtractor {
    public struct Options: Sendable {
        /// Longest user sentence considered, in characters. Longer ones
        /// are pasted documents, not statements about the user.
        public var maxSentenceLength: Int
        /// Minimum candidates per pass before dedupe.
        public var maxCandidatesPerMessage: Int
        public init(maxSentenceLength: Int = 120, maxCandidatesPerMessage: Int = 3) {
            self.maxSentenceLength = maxSentenceLength
            self.maxCandidatesPerMessage = maxCandidatesPerMessage
        }
    }

    static let rememberPatterns = [
        "请记住", "以后记住", "记住一下", "你要记住", "记住：", "记住:", "记住",
    ]
    static let selfStatementPrefixes = [
        "我是", "我在", "我要", "我喜欢", "我不", "我通常", "我用", "我住", "我在做", "我负责", "我打算",
        "我这", "我下", "我明", "我今", "我后",
    ]
    static let timeExpressions = [
        "今天", "明天", "后天", "这周", "本周", "下周", "周初", "周末", "月底", "年初", "今年",
        "周一", "周二", "周三", "周四", "周五", "周六", "周日", "星期一", "星期二", "星期三", "星期四", "星期五",
    ]

    public static func extract(
        from messages: [ExtractionMessage], options: Options = Options()
    ) -> [MemoryCandidate] {
        var out: [MemoryCandidate] = []
        for message in messages where message.role == "user" {
            let parts = Self.sentences(of: message.content)
            var count = 0
            for sentence in parts where count < options.maxCandidatesPerMessage {
                // A pasted document is not a statement about the user.
                guard sentence.count <= options.maxSentenceLength else { continue }
                if let c = Self.explicit(sentence, message) { out.append(c); count += 1; continue }
                if let c = Self.selfStatement(sentence, message) { out.append(c); count += 1 }
            }
        }
        return Self.dedupe(out)
    }

    /// Minimal message shape the rule layer needs; `ConversationMessage`
    /// maps onto it so ContextLayer does not depend on WorkStore.
    public struct ExtractionMessage: Sendable, Equatable {
        public let role: String
        public let content: String
        public let sourceRef: String
        public init(role: String, content: String, sourceRef: String) {
            self.role = role
            self.content = content
            self.sourceRef = sourceRef
        }
        public static func user(_ content: String, sourceRef: String) -> ExtractionMessage {
            ExtractionMessage(role: "user", content: content, sourceRef: sourceRef)
        }
    }

    // MARK: - Rules

    static func explicit(_ sentence: String, _ m: ExtractionMessage) -> MemoryCandidate? {
        let s = sentence.trimmingCharacters(in: .whitespaces)
        guard let pattern = rememberPatterns.first(where: { s.hasPrefix($0) }) else { return nil }
        var rest = String(s.dropFirst(pattern.count))
        rest = rest.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "：:，,。.")))
        guard rest.count >= 2 else { return nil }
        return MemoryCandidate(
            layer: inferLayer(rest), key: key(for: rest), content: rest, confidence: .asserted,
            evidence: s, sourceRef: m.sourceRef, origin: "rule.explicit"
        )
    }

    static func selfStatement(_ sentence: String, _ m: ExtractionMessage) -> MemoryCandidate? {
        let s = sentence.trimmingCharacters(in: .whitespaces)
        guard s.count >= 4, let prefix = selfStatementPrefixes.first(where: { s.hasPrefix($0) }) else { return nil }
        // Strip a trailing question so "我是不是该…" is not a statement.
        guard !s.hasSuffix("？"), !s.hasSuffix("?") else { return nil }
        let hasTime = timeExpressions.contains { s.contains($0) }
        let layer: MemoryLayer
        if hasTime {
            layer = .state
        } else if prefix == "我喜欢" || prefix == "我不" {
            layer = .preference
        } else {
            layer = .profile
        }
        return MemoryCandidate(
            layer: layer, key: key(for: s), content: s, confidence: .pending,
            evidence: s, sourceRef: m.sourceRef, origin: "rule.self"
        )
    }

    static func inferLayer(_ text: String) -> MemoryLayer {
        if timeExpressions.contains(where: { text.contains($0) }) { return .state }
        if text.hasPrefix("我喜欢") || text.hasPrefix("我不") || text.contains(" prefers ") { return .preference }
        return .profile
    }

    /// Stable-ish key: first clause before a comma/verb-ish break, so
    /// "我在 Acme 做前端" and "我在 Acme 做后端" collide on purpose (one
    /// supersedes the other) while unrelated facts get distinct keys.
    static func key(for text: String) -> String {
        let head = text.split(whereSeparator: { "，,。.！!；;".contains($0) }).first.map(String.init) ?? text
        let stop = ["是", "在", "要", "喜欢", "通常", "用", "住", "负责", "打算", "做"]
        for s in stop {
            if let r = head.range(of: s) {
                let k = String(head[head.startIndex..<r.lowerBound]) + s
                if k.count >= 2 { return k }
            }
        }
        return String(head.prefix(12))
    }

    /// Split on terminal punctuation but *keep* the mark, so a question
    /// ("我是不是该去？") can be told apart from a statement afterwards.
    static func sentences(of text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if "。！!？?\n".contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { out.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { out.append(tail) }
        return out
    }

    static func dedupe(_ candidates: [MemoryCandidate]) -> [MemoryCandidate] {
        var seen = Set<String>()
        var out: [MemoryCandidate] = []
        for c in candidates {
            let id = "\(c.layer.rawValue)|\(c.key)|\(c.content)"
            if seen.insert(id).inserted { out.append(c) }
        }
        return out
    }
}

// MARK: - Model layer

/// What the model layer may see: the new messages only — never the
/// memory store (roadmap §2.1: "仅发送当前对话文本（不发记忆库）").
public struct ExtractionRequest: Sendable, Equatable {
    public let messages: [MemoryExtractor.ExtractionMessage]
    public init(messages: [MemoryExtractor.ExtractionMessage]) { self.messages = messages }
}

/// One parsed item of the model's JSON answer. Unknown fields are
/// ignored; a malformed item is dropped, not fatal.
public struct ModelMemoryItem: Decodable, Sendable, Equatable {
    public let layer: String
    public let key: String
    public let content: String
    public let confidence: String?

    public init(layer: String, key: String, content: String, confidence: String? = nil) {
        self.layer = layer
        self.key = key
        self.content = content
        self.confidence = confidence
    }
}

public enum MemoryExtractionParser {
    public static let systemPrompt = """
    你是一个记忆提取器。给你一段用户与助手的对话，找出其中值得长期记住的、关于用户本人的事实。
    只输出 JSON 数组，不要解释。每项格式：{"layer":"profile|state|episode|preference","key":"简短键","content":"一句话事实","confidence":"pending"}
    规则：
    - 只记关于用户本人的稳定事实、正在进行的事、偏好；不记闲聊、不记助手说的话、不记一次性问题。
    - 没有值得记的就输出 []。
    - content 用第三人称陈述句，不超过 40 字。
    - 不要把文档内容、代码、敏感信息（密码、证件、银行卡、健康诊断）当作事实。
    """

    /// Lenient parse: accepts a bare array, an object with `items`, or a
    /// JSON array wrapped in a ```json fence. Returns [] on anything else.
    public static func parse(_ text: String) -> [ModelMemoryItem] {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```") {
            body = body.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = body.data(using: .utf8) else { return [] }
        let decoder = JSONDecoder()
        if let items = try? decoder.decode([ModelMemoryItem].self, from: data) { return items }
        if let wrapped = try? decoder.decode([String: [ModelMemoryItem]].self, from: data), let items = wrapped["items"] { return items }
        // Tolerate a trailing comma or prose after the array: take the
        // outermost [...] substring and retry once.
        if let open = body.firstIndex(of: "["), let close = body.lastIndex(of: "]"), open < close {
            let inner = String(body[open...close])
            if let d = inner.data(using: .utf8), let items = try? decoder.decode([ModelMemoryItem].self, from: d) { return items }
        }
        return []
    }

    /// Convert parsed items to candidates, dropping ones with an unknown
    /// layer or empty content. Everything from the model is `pending`.
    public static func candidates(from items: [ModelMemoryItem], sourceRef: String) -> [MemoryCandidate] {
        items.compactMap { item in
            guard let layer = MemoryLayer(rawValue: item.layer) else { return nil }
            let content = item.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard content.count >= 2 else { return nil }
            let key = item.key.trimmingCharacters(in: .whitespaces).isEmpty ? MemoryExtractor.key(for: content) : item.key
            return MemoryCandidate(
                layer: layer, key: key, content: content, confidence: .pending,
                evidence: content, sourceRef: sourceRef, origin: "model"
            )
        }
    }
}
