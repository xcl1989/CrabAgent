import ContextLayer
import Foundation
import ProviderKit
import WorkStore

/// Cross-source "Morning Briefing" (upgrade design Phase 3.2 / tools roadmap §2.4).
///
/// Correlates today's schedule (respecting privacy tier), open todos, recent
/// conversation summaries, recent notes, and sendable confirmed memories into
/// ≤ 3 concrete, actionable insights with source deep-links.
public struct MorningBriefing: Codable, Sendable, Equatable {
    public struct Insight: Codable, Sendable, Equatable, Identifiable {
        public enum TargetKind: String, Codable, Sendable {
            case conversation, todo, note, none
        }

        public var id: String { "\(targetKind.rawValue)-\(targetID ?? headline)" }
        public let headline: String
        public let rationale: String
        public let targetKind: TargetKind
        public let targetID: String?

        public init(headline: String, rationale: String, targetKind: TargetKind = .none, targetID: String? = nil) {
            self.headline = headline
            self.rationale = rationale
            self.targetKind = targetKind
            self.targetID = targetID
        }
    }

    public let dateKey: String
    public let generatedAt: Date
    public let insights: [Insight]

    public init(dateKey: String, generatedAt: Date = Date(), insights: [Insight]) {
        self.dateKey = dateKey
        self.generatedAt = generatedAt
        self.insights = insights
    }
}

public struct MorningBriefingService: Sendable {
    public struct Input: Sendable {
        public let scheduleLines: [String]   // Already tier-filtered (busy-only in basic mode!)
        public let openTodos: [Todo]
        public let recentConversations: [Conversation]
        public let recentNotes: [Note]
        public let memories: [Memory]
        public let locationLabel: String?

        public init(
            scheduleLines: [String], openTodos: [Todo],
            recentConversations: [Conversation], recentNotes: [Note], memories: [Memory],
            locationLabel: String? = nil
        ) {
            self.scheduleLines = scheduleLines
            self.openTodos = openTodos
            self.recentConversations = recentConversations
            self.recentNotes = recentNotes
            self.memories = memories
            self.locationLabel = locationLabel
        }
    }

    private let transport: (any TextCompletionTransport)?

    public init(transport: (any TextCompletionTransport)?) {
        self.transport = transport
    }

    public func generate(input: Input, now: Date = Date()) async -> MorningBriefing? {
        guard let transport else { return nil }
        let prompt = Self.buildPrompt(input: input, now: now)
        guard !prompt.isEmpty else { return nil }

        let req = TextCompletionRequest(
            systemPrompt: """
            你是用户的随身个人助理。请根据今天及未来几天的多源本地信息，提炼最多 3 条「今天最值得注意的关联或提前准备提醒」。
            要求：
            1. 只基于给出的事实，不要编造没发生的事；每条说明依据。若未来 1–2 天有重要日程需要今天提前准备，优先提示。
            2. 输出纯 JSON 数组，不要 Markdown 代码块，格式：
               [{"headline":"≤24字结论","rationale":"≤45字原因和建议","target_kind":"conversation|todo|note|none","target_id":"对应id或null"}]
            3. 如果信息不足以形成有价值关联，返回空数组 []。
            """,
            userPrompt: prompt,
            maxTokens: 550
        )
        guard let raw = try? await transport.complete(req) else { return nil }
        let insights = Self.parseInsights(from: raw)
        guard !insights.isEmpty else { return nil }
        return MorningBriefing(dateKey: Self.dayKey(now), generatedAt: now, insights: Array(insights.prefix(3)))
    }

    public static func buildPrompt(input: Input, now: Date) -> String {
        var sections: [String] = []
        if !input.scheduleLines.isEmpty {
            sections.append("【近期日程（含未来几天）】\n" + input.scheduleLines.prefix(10).joined(separator: "\n"))
        }
        if !input.openTodos.isEmpty {
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            let lines = input.openTodos.prefix(10).map { t -> String in
                let due = t.dueAt.map { ($0 < now ? "（已逾期 " : "（截止 ") + df.string(from: $0) + "）" } ?? ""
                return "- [id:\(t.id)] \(t.title)\(due)"
            }
            sections.append("【未完成待办】\n" + lines.joined(separator: "\n"))
        }
        let recentCutoff = now.addingTimeInterval(-3 * 86_400)
        let convs = input.recentConversations.filter { $0.lastActiveAt >= recentCutoff && $0.lastMessageSeq > 0 }.prefix(6)
        if !convs.isEmpty {
            let lines = convs.map { c -> String in
                let s = c.summary.map { " — \($0)" } ?? ""
                return "- [id:\(c.id)] \(c.title)\(s)"
            }
            sections.append("【近 3 天对话】\n" + lines.joined(separator: "\n"))
        }
        let notes = input.recentNotes.filter { $0.updatedAt >= recentCutoff }.prefix(5)
        if !notes.isEmpty {
            let lines = notes.map { "- [id:\($0.id)] \($0.title)：\(String($0.body.prefix(100)))" }
            sections.append("【近 3 天笔记】\n" + lines.joined(separator: "\n"))
        }
        // Strict outbound filter: only confirmed, sendable, non-sensitive memories.
        let safeMemories = input.memories
            .filter { !$0.archived && $0.confidence == .asserted && ContextRenderer.maySend($0) }
            .prefix(8)
        if !safeMemories.isEmpty {
            sections.append("【已知背景】\n" + safeMemories.map { "- \($0.content)" }.joined(separator: "\n"))
        }
        // Require at least 2 active signals so the card is genuinely cross-source.
        guard sections.count >= 2 else { return "" }
        if let loc = input.locationLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
            sections.insert("【当前位置】\(loc)", at: 0)
        }
        return sections.joined(separator: "\n\n")
    }

    public static func parseInsights(from raw: String) -> [MorningBriefing.Insight] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start < end {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return array.compactMap { item in
            guard let headline = (item["headline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !headline.isEmpty else { return nil }
            let rationale = ((item["rationale"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let kindRaw = (item["target_kind"] as? String) ?? "none"
            let kind = MorningBriefing.Insight.TargetKind(rawValue: kindRaw) ?? .none
            let targetID = (item["target_id"] as? String).flatMap { $0.isEmpty || $0 == "null" ? nil : $0 }
            return MorningBriefing.Insight(headline: headline, rationale: rationale, targetKind: kind, targetID: targetID)
        }
    }

    public static func dayKey(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: date)
    }
}
