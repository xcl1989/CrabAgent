import Foundation

/// User-authored memory ("tell the assistant one thing about me"). Pure
/// validation + construction; the store does the writing.
///
/// Rules that differ from conversation-mined memory:
///   - `confidence` is `.asserted` and `source` is `.userEdit`: the user
///     typed it, so it never needs the pending inbox.
///   - Sensitive words are allowed (the user chose to write them), but the
///     entry starts with `allowsModelSend = false` so nothing leaves the
///     device until the user flips that switch deliberately.
///   - The key is derived from the content so re-typing the same fact
///     supersedes instead of duplicating.
public enum ProfileEditor {
    public struct Draft: Equatable, Sendable {
        public var layer: MemoryLayer
        public var content: String
        public init(layer: MemoryLayer, content: String) { self.layer = layer; self.content = content }
    }

    public enum Rejection: Equatable, Sendable, Error {
        case empty
        case tooLong(Int)
        case controlCharacters
        case layerNotAllowed(MemoryLayer)

        public var message: String {
            switch self {
            case .empty: "写点什么吧。"
            case .tooLong(let max): "太长了，请精简到 \(max) 字以内。"
            case .controlCharacters: "内容里有不支持的控制字符。"
            case .layerNotAllowed: "这一类只能从对话中提炼。"
            }
        }
    }

    public static let maxLength = 120
    /// Layers a person would write down about themselves. Episodes are
    /// things that *happened*; the user does not author those.
    public static let authorableLayers: [MemoryLayer] = [.profile, .preference, .state]

    public static func validate(_ draft: Draft) -> Rejection? {
        let text = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        guard text.count <= maxLength else { return .tooLong(maxLength) }
        guard text.rangeOfCharacter(from: .controlCharacters) == nil else { return .controlCharacters }
        guard authorableLayers.contains(draft.layer) else { return .layerNotAllowed(draft.layer) }
        return nil
    }

    /// Stable key for a user-authored fact: the first meaningful token run,
    /// lower-cased, so "我对海鲜过敏" and "我对海鲜过敏。" share a key.
    public static func key(for content: String) -> String {
        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "[，。！？,.!?；;：:\\s]+", with: " ", options: .regularExpression)
        let words = cleaned.split(separator: " ").map(String.init)
        return words.prefix(3).joined(separator: " ").isEmpty ? String(cleaned.prefix(24)) : words.prefix(3).joined(separator: " ")
    }

    public static func memory(from draft: Draft, existing: [Memory], now: Date = .now) -> MemoryWriter.Outcome {
        let text = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let sensitive = MemoryWriter.sensitivePatterns.contains { p in
            !p.isEmpty && text.range(of: p, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let memory = Memory(
            layer: draft.layer, key: key(for: text), content: text,
            confidence: .asserted, source: .userEdit, sourceRef: "user-edit",
            now: now, allowsModelSend: !sensitive,
            pinned: draft.layer == .profile && !existing.contains { $0.layer == .profile && $0.pinned }
        )
        // The user asked for this exact text, so the writer's sensitive filter
        // must not reject it; allowsModelSend=false on the Memory itself is
        // what keeps it local until the user opts in.
        return MemoryWriter.write(memory, into: existing, userRequestedSensitive: true, now: now)
    }
}
