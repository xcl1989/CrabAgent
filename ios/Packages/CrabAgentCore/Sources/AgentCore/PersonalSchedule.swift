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

    /// Compute free intervals within `window` after subtracting `busy` blocks.
    /// Pure privacy-preserving helper: operates strictly on timestamps and
    /// never sees event titles, locations, or attendees.
    public static func freeSlots(
        busy: [Self],
        within window: DateInterval,
        minDurationMinutes: Int = 30
    ) -> [Self] {
        let minSeconds = TimeInterval(max(5, minDurationMinutes) * 60)
        guard window.duration >= minSeconds else { return [] }
        let mergedBusy = merged(busy, within: window)
        var slots: [Self] = []
        var cursor = window.start
        for block in mergedBusy {
            if block.start > cursor, block.start.timeIntervalSince(cursor) >= minSeconds,
               let gap = Self(start: cursor, end: block.start) {
                slots.append(gap)
            }
            if block.end > cursor { cursor = block.end }
        }
        if window.end > cursor, window.end.timeIntervalSince(cursor) >= minSeconds,
           let tail = Self(start: cursor, end: window.end) {
            slots.append(tail)
        }
        return slots
    }
}

/// Shared strict ISO 8601 date parser (mandatory timezone offset).
enum ScheduleISO8601 {
    static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(
            of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$"#,
            options: .regularExpression
        ) != nil else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFrac.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed)
    }

    static func parseDay(_ raw: String?, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let parts = trimmed.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.timeZone = calendar.timeZone
        return calendar.date(from: comps)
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
        guard let title, let date = ScheduleISO8601.parse(due) else { return nil }
        return Self(title: title, due: date, now: now)
    }

    var summary: String {
        let date = due.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "zh_CN")))
        return "\(title)\n\(date)（本机时间）"
    }
}

public struct CalendarEventDraft: Equatable, Sendable {
    public let title: String
    public let start: Date
    public let end: Date
    public let location: String?
    public let notes: String?
    public let isAllDay: Bool

    public init?(
        title: String,
        start: Date,
        end: Date,
        location: String? = nil,
        notes: String? = nil,
        isAllDay: Bool = false,
        now: Date = .now
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 120,
              cleanTitle.rangeOfCharacter(from: .controlCharacters) == nil,
              start.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite,
              end > start,
              end.timeIntervalSince(start) <= 7 * 86_400,
              end > now else { return nil }
        self.title = cleanTitle
        self.start = start
        self.end = end
        let cleanLoc = location?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.location = (cleanLoc?.isEmpty ?? true) ? nil : String(cleanLoc!.prefix(200))
        let cleanNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = (cleanNotes?.isEmpty ?? true) ? nil : String(cleanNotes!.prefix(1000))
        self.isAllDay = isAllDay
    }

    public static func parse(
        title: String?,
        start: String?,
        end: String?,
        location: String? = nil,
        notes: String? = nil,
        isAllDay: Bool = false,
        now: Date = .now
    ) -> Self? {
        guard let title,
              let startDate = ScheduleISO8601.parse(start),
              let endDate = ScheduleISO8601.parse(end) else { return nil }
        return Self(
            title: title,
            start: startDate,
            end: endDate,
            location: location,
            notes: notes,
            isAllDay: isAllDay,
            now: now
        )
    }

    public var summary: String {
        let zh = Locale(identifier: "zh_CN")
        let startStr = start.formatted(Date.FormatStyle(date: .abbreviated, time: isAllDay ? .omitted : .shortened).locale(zh))
        let endStr: String
        if Calendar.current.isDate(start, inSameDayAs: end) && !isAllDay {
            endStr = end.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(zh))
        } else {
            endStr = end.formatted(Date.FormatStyle(date: .abbreviated, time: isAllDay ? .omitted : .shortened).locale(zh))
        }
        var lines = [title, "\(startStr) – \(endStr)\(isAllDay ? "（全天）" : "（本机时间）")"]
        if let location { lines.append("地点：\(location)") }
        return lines.joined(separator: "\n")
    }
}

public struct SystemReminderItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let dueAt: Date?
    public let listName: String
    public let notes: String?

    public init(id: String, title: String, dueAt: Date? = nil, listName: String = "", notes: String? = nil) {
        self.id = id
        self.title = title
        self.dueAt = dueAt
        self.listName = listName
        self.notes = notes
    }
}

/// No permission prompts from the model path. Only foreground UI can ask.
@MainActor
public protocol ReminderWriting: Sendable {
    func saveAuthorized(_ draft: ReminderDraft) throws
}

/// No permission prompts from the model path. Only foreground UI can ask.
@MainActor
public protocol CalendarWriting: Sendable {
    func saveAuthorizedEvent(_ draft: CalendarEventDraft) throws
}

/// Privacy-preserving busy-block provider: exposes only timestamps, never
/// titles, locations, notes, or attendees.
@MainActor
public protocol ScheduleFreeSlotProviding: Sendable {
    func busyBlocks(from start: Date, to end: Date) throws -> [BusyBlock]
}

/// Opt-in reader/completer for iOS Reminders. Never prompts from the model path.
@MainActor
public protocol ReminderReading: Sendable {
    var allowsModelRead: Bool { get }
    func fetchIncompleteReminders(limit: Int) async throws -> [SystemReminderItem]
    func completeAuthorizedReminder(id: String) async throws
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

    public static func createCalendarEventTool(writer: any CalendarWriting) -> Definition {
        Definition(
            name: "create_calendar_event",
            description: "仅当用户明确要求创建日程/会议时调用。写入 iPhone 系统日历，需用户确认；开始或结束时间不明确先询问。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "title": .object(["type": .string("string"), "description": .string("日程标题，1–120 字，单行")]),
                    "start_at": .object(["type": .string("string"), "description": .string("开始时间，ISO 8601 含秒和时区偏移")]),
                    "end_at": .object(["type": .string("string"), "description": .string("结束时间，ISO 8601 含秒和时区偏移，必须晚于 start_at")]),
                    "location": .object(["type": .string("string"), "description": .string("地点或会议室（可选）")]),
                    "notes": .object(["type": .string("string"), "description": .string("备注或议程（可选）")]),
                    "is_all_day": .object(["type": .string("boolean"), "description": .string("是否全天日程，默认 false")]),
                ]),
                "required": .array([.string("title"), .string("start_at"), .string("end_at")]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: true,
            validateArguments: { arguments in
                calendarEventDraft(arguments) == nil
                    ? "日程需要单行标题以及合法的开始/结束时间（ISO 8601 含时区，结束晚于开始且在未来）。"
                    : nil
            }
        ) { arguments in
            guard let draft = calendarEventDraft(arguments) else {
                return ToolReceipt(ok: false, output: "", error: "日程参数无效：请检查标题及 ISO 8601 起止时间。")
            }
            do {
                try await writer.saveAuthorizedEvent(draft)
                return ToolReceipt(ok: true, output: "已添加到 iPhone 日历。\n\(draft.summary)")
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    /// Privacy-safe schedule availability lookup: never exposes event titles,
    /// attendees, or locations — returns only free time intervals.
    public static func findFreeSlotsTool(provider: any ScheduleFreeSlotProviding) -> Definition {
        Definition(
            name: "find_free_slots",
            description: "查询用户在某一天或连续几天（最多 7 天）的空闲时间段，用于安排会议或规划时间。仅返回空闲区间，不读取任何日程标题或详情。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "date": .object(["type": .string("string"), "description": .string("起始日期 YYYY-MM-DD（本机时区），默认今天")]),
                    "days": .object(["type": .string("integer"), "description": .string("查询天数 1–7，默认 1")]),
                    "min_minutes": .object(["type": .string("integer"), "description": .string("最短空闲时长（分钟），默认 30")]),
                    "workday_start_hour": .object(["type": .string("integer"), "description": .string("每日起始小时（0–23），默认 9")]),
                    "workday_end_hour": .object(["type": .string("integer"), "description": .string("每日结束小时（1–24），默认 19")]),
                ]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: false
        ) { arguments in
            let calendar = Calendar.autoupdatingCurrent
            let anchorDay: Date
            if let rawDate = arguments["date"]?.anyValue as? String, !rawDate.isEmpty {
                guard let parsed = ScheduleISO8601.parseDay(rawDate, calendar: calendar) else {
                    return ToolReceipt(ok: false, output: "", error: "date 必须为 YYYY-MM-DD 格式。")
                }
                anchorDay = parsed
            } else {
                anchorDay = calendar.startOfDay(for: Date())
            }
            let days = min(7, max(1, (arguments["days"]?.anyValue as? Int) ?? 1))
            let minMinutes = min(480, max(15, (arguments["min_minutes"]?.anyValue as? Int) ?? 30))
            let startHour = min(22, max(0, (arguments["workday_start_hour"]?.anyValue as? Int) ?? 9))
            let endHour = min(24, max(startHour + 1, (arguments["workday_end_hour"]?.anyValue as? Int) ?? 19))

            guard let rangeEnd = calendar.date(byAdding: .day, value: days, to: anchorDay) else {
                return ToolReceipt(ok: false, output: "", error: "日期范围计算失败。")
            }
            do {
                let busy = try await provider.busyBlocks(from: anchorDay, to: rangeEnd)
                let dayFormatter = DateFormatter()
                dayFormatter.locale = Locale(identifier: "zh_CN")
                dayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
                let timeFormatter = DateFormatter()
                timeFormatter.locale = Locale(identifier: "zh_CN")
                timeFormatter.dateFormat = "HH:mm"
                let now = Date()

                var lines: [String] = []
                for offset in 0..<days {
                    guard let dayStart = calendar.date(byAdding: .day, value: offset, to: anchorDay),
                          let winStartRaw = calendar.date(byAdding: .hour, value: startHour, to: dayStart),
                          let winEnd = calendar.date(byAdding: .hour, value: endHour, to: dayStart) else { continue }
                    let winStart = max(winStartRaw, calendar.isDate(dayStart, inSameDayAs: now) ? now : winStartRaw)
                    let header = dayFormatter.string(from: dayStart)
                    guard winStart < winEnd else {
                        lines.append("\(header)：今日剩余工作时段已结束")
                        continue
                    }
                    let free = BusyBlock.freeSlots(
                        busy: busy,
                        within: DateInterval(start: winStart, end: winEnd),
                        minDurationMinutes: minMinutes
                    )
                    if free.isEmpty {
                        lines.append("\(header)：无 ≥\(minMinutes) 分钟的空闲时段")
                    } else {
                        let rendered: [String] = free.map { slot -> String in
                            let mins = Int(slot.end.timeIntervalSince(slot.start) / 60)
                            return "\(timeFormatter.string(from: slot.start))–\(timeFormatter.string(from: slot.end))（\(mins)分钟）"
                        }
                        lines.append("\(header)：\(rendered.joined(separator: "、"))")
                    }
                }
                return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    public static func listSystemRemindersTool(reader: any ReminderReading) -> Definition {
        Definition(
            name: "list_system_reminders",
            description: "读取 iPhone 系统「提醒事项」中尚未完成的提醒（仅在用户在设置中开启提醒读取授权后可用）。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "limit": .object(["type": .string("integer"), "description": .string("最多返回条数 1–30，默认 15")]),
                ]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: false
        ) { arguments in
            let limit = min(30, max(1, (arguments["limit"]?.anyValue as? Int) ?? 15))
            do {
                let items = try await reader.fetchIncompleteReminders(limit: limit)
                if items.isEmpty {
                    return ToolReceipt(ok: true, output: "系统「提醒事项」中没有未完成的提醒。")
                }
                let df = DateFormatter()
                df.locale = Locale(identifier: "zh_CN")
                df.dateFormat = "MM-dd HH:mm"
                let lines = items.map { item -> String in
                    let due = item.dueAt.map { " | 截止 \(df.string(from: $0))" } ?? ""
                    let list = item.listName.isEmpty ? "" : " [\(item.listName)]"
                    return "- [id:\(item.id)] \(item.title)\(list)\(due)"
                }
                return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    public static func completeSystemReminderTool(reader: any ReminderReading) -> Definition {
        Definition(
            name: "complete_system_reminder",
            description: "将 iPhone 系统「提醒事项」中某条提醒标记为已完成（需用户确认）。先用 list_system_reminders 获取 reminder_id。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "reminder_id": .object(["type": .string("string"), "description": .string("list_system_reminders 返回的 id")]),
                    "title": .object(["type": .string("string"), "description": .string("提醒标题（用于在确认卡片中展示给用户）")]),
                ]),
                "required": .array([.string("reminder_id")]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: true,
            validateArguments: { arguments in
                guard let id = arguments["reminder_id"]?.anyValue as? String,
                      !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "需要有效的 reminder_id。"
                }
                return nil
            }
        ) { arguments in
            guard let id = arguments["reminder_id"]?.anyValue as? String else {
                return ToolReceipt(ok: false, output: "", error: "需要有效的 reminder_id。")
            }
            do {
                try await reader.completeAuthorizedReminder(id: id)
                let label = (arguments["title"]?.anyValue as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
                return ToolReceipt(ok: true, output: "已在系统「提醒事项」中完成：\(label)")
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    private static func reminderDraft(_ arguments: [String: JSONValue]) -> ReminderDraft? {
        ReminderDraft.parse(title: arguments["title"]?.anyValue as? String, due: arguments["due_at"]?.anyValue as? String)
    }

    private static func calendarEventDraft(_ arguments: [String: JSONValue]) -> CalendarEventDraft? {
        CalendarEventDraft.parse(
            title: arguments["title"]?.anyValue as? String,
            start: arguments["start_at"]?.anyValue as? String,
            end: arguments["end_at"]?.anyValue as? String,
            location: arguments["location"]?.anyValue as? String,
            notes: arguments["notes"]?.anyValue as? String,
            isAllDay: (arguments["is_all_day"]?.anyValue as? Bool) ?? false
        )
    }
}
