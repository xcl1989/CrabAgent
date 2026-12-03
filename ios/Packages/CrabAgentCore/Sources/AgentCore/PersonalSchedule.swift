import Foundation
import ProviderKit
import WorkStore

public struct BusyBlock: Equatable, Sendable {
    public let start: Date
    public let end: Date

    public init?(start: Date, end: Date) {
        guard start < end else { return nil }
        self.start = start
        self.end = end
    }

    /// Clip to the displayed day and coalesce overlapping/adjacent slots.
    public static func merged(_ blocks: [Self], within day: DateInterval) -> [Self] {
        let clipped = blocks.compactMap { Self(start: max($0.start, day.start), end: min($0.end, day.end)) }
        var result: [Self] = []
        for block in clipped.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, last.end >= block.start {
                result[result.count - 1] = Self(start: last.start, end: max(last.end, block.end))!
            } else {
                result.append(block)
            }
        }
        return result
    }
}

public struct ReminderDraft: Equatable, Sendable {
    public let title: String
    public let due: Date

    public init?(title: String, due: Date, now: Date = .now) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 120, title.rangeOfCharacter(from: .controlCharacters) == nil,
              due.timeIntervalSinceReferenceDate.isFinite, due > now else { return nil }
        self.title = title
        self.due = due
    }

    static func parse(title: String?, due: String?, now: Date = .now) -> Self? {
        guard let title, let due,
              // Strict ISO 8601 with a mandatory offset; fractional seconds allowed.
              due.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$"#, options: .regularExpression) != nil
        else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: due) ?? ISO8601DateFormatter().date(from: due)
        guard let date else { return nil }
        return Self(title: title, due: date, now: now)
    }

    var summary: String {
        let date = due.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "zh_CN")))
        return "\(title)\n\(date)（本机时间）"
    }
}

/// No permission prompts from the model path. Only foreground UI can ask.
@MainActor
public protocol ReminderWriting: Sendable {
    func saveAuthorized(_ draft: ReminderDraft) throws
}

extension ToolRegistry {
    public static func createReminderTool(writer: any ReminderWriting) -> Definition {
        Definition(
            name: "create_reminder",
            description: "仅当用户本轮明确要求设置提醒时调用。写入 iPhone 提醒事项，需用户确认；不确定具体提醒时间就先询问。拒绝或失败后不要重复调用。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "title": .object(["type": .string("string"), "description": .string("提醒标题，1–120 字，单行")]),
                    "due_at": .object(["type": .string("string"), "description": .string("未来的 ISO 8601 时间，必须带秒和时区偏移")]),
                ]),
                "required": .array([.string("title"), .string("due_at")]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: true,
            validateArguments: { arguments in
                reminderDraft(arguments) == nil ? "提醒需要单行标题和未来的明确时间（含时区）。" : nil
            }
        ) { arguments in
            guard let draft = reminderDraft(arguments) else {
                return ToolReceipt(ok: false, output: "", error: "提醒需要单行标题和未来的明确时间（含时区）。")
            }
            do {
                try await writer.saveAuthorized(draft)
                return ToolReceipt(ok: true, output: "已添加到 iPhone 提醒事项。\n\(draft.summary)")
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    private static func reminderDraft(_ arguments: [String: JSONValue]) -> ReminderDraft? {
        ReminderDraft.parse(title: arguments["title"]?.anyValue as? String, due: arguments["due_at"]?.anyValue as? String)
    }
}
