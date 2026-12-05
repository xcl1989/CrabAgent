import Foundation
import ProviderKit
import WorkStore

/// Weekly Review generator (upgrade design Phase 3.2 / tools roadmap §2.5).
///
/// Aggregates this week's completed/open todos, active conversations, notes,
/// and artifacts into a clean Markdown report. Never sends personal memories
/// or calendar details outbound.
public struct WeeklyReviewService: Sendable {
    public enum Outcome: Sendable, Equatable {
        case generated(markdown: String, filename: String)
        case insufficientData
        case noProvider
        case failed(String)
    }

    private let transport: (any TextCompletionTransport)?

    public init(transport: (any TextCompletionTransport)?) {
        self.transport = transport
    }

    public func generate(from state: WorkState, now: Date = Date()) async -> Outcome {
        let weekStart = Self.startOfWeek(for: now)
        let material = Self.collectMaterial(from: state, since: weekStart)
        guard !material.isEmpty else { return .insufficientData }
        guard let transport else { return .noProvider }

        let req = TextCompletionRequest(
            systemPrompt: """
            你是用户的个人助理。请根据本周工作记录整理一份简洁、可直接发出的中文 Markdown 周报。
            固定包含三个二级标题：
            ## 本周完成
            ## 进行中与待跟进
            ## 下周计划
            要求：只依据提供的记录提炼，不编造项目或数字，条理清晰、重点突出。
            """,
            userPrompt: material,
            maxTokens: 1200
        )
        do {
            let markdown = try await transport.complete(req).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !markdown.isEmpty else { return .failed("模型返回为空") }
            let cal = Calendar(identifier: .iso8601)
            let year = cal.component(.yearForWeekOfYear, from: now)
            let week = cal.component(.weekOfYear, from: now)
            let filename = String(format: "weekly-report-%04d-w%02d", year, week)
            return .generated(markdown: markdown, filename: filename)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public static func startOfWeek(for date: Date) -> Date {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: comps) ?? date.addingTimeInterval(-7 * 86_400)
    }

    public static func collectMaterial(from state: WorkState, since: Date) -> String {
        var sections: [String] = []

        let doneTodos = state.todos.values
            .filter { $0.done && ($0.completedAt ?? $0.createdAt) >= since }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
        if !doneTodos.isEmpty {
            sections.append("【本周已完成待办】\n" + doneTodos.prefix(20).map { "- \($0.title)" }.joined(separator: "\n"))
        }

        let openTodos = state.openTodos().prefix(15)
        if !openTodos.isEmpty {
            sections.append("【进行中待办】\n" + openTodos.map { "- \($0.title)" }.joined(separator: "\n"))
        }

        let convs = state.conversations.values
            .filter { $0.lastActiveAt >= since && $0.lastMessageSeq > 0 }
            .sorted { $0.lastActiveAt > $1.lastActiveAt }
            .prefix(15)
        if !convs.isEmpty {
            let lines = convs.map { c -> String in
                let detail = c.summary.map { "：\($0)" } ?? ""
                return "- \(c.title)\(detail)"
            }
            sections.append("【本周讨论过的主题】\n" + lines.joined(separator: "\n"))
        }

        let notes = state.notes.values
            .filter { $0.updatedAt >= since }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(12)
        if !notes.isEmpty {
            let lines = notes.map { "- \($0.title)：\(String($0.body.prefix(160)))" }
            sections.append("【本周笔记】\n" + lines.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    /// True on Friday afternoon (14:00+) so TodayView can surface the weekly prompt.
    public static func isFridayAfternoon(_ date: Date = Date()) -> Bool {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: date) // 6 == Friday in Gregorian
        let hour = cal.component(.hour, from: date)
        return weekday == 6 && hour >= 14
    }
}
