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

public struct CalendarEventItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String?
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let calendarName: String?
    public let notes: String?
    public let isBusyOnly: Bool

    public init(
        id: String,
        title: String? = nil,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        calendarName: String? = nil,
        notes: String? = nil,
        isBusyOnly: Bool = false
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.calendarName = calendarName
        self.notes = notes
        self.isBusyOnly = isBusyOnly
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

/// Reader for iOS Calendar events. Respects the user's calendar privacy mode
/// (off → throws not connected; basic → busy-only items without titles;
/// detailed → full event details). Never triggers system permission prompts
/// from the model path.
@MainActor
public protocol CalendarReading: Sendable {
    func fetchEvents(from start: Date, to end: Date) throws -> [CalendarEventItem]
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

    /// Lists calendar events in a date range, respecting the user's calendar
    /// privacy mode (detailed vs busy-only).
    public static func listCalendarEventsTool(
        reader: any CalendarReading,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> Definition {
        Definition(
            name: "list_calendar_events",
            description: "查询 iPhone 系统日历在指定日期或未来一段时间（默认从今天起 7 天，最多 31 天）内的日程安排（含全天日程）。用户问今天、明天、本周或近期有什么日程/会议时优先调用。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "start_date": .object(["type": .string("string"), "description": .string("起始日期 YYYY-MM-DD（本机时区），默认今天")]),
                    "end_date": .object(["type": .string("string"), "description": .string("结束日期 YYYY-MM-DD（含当天，可选；传了则覆盖 days，跨度最多 31 天）")]),
                    "days": .object(["type": .string("integer"), "description": .string("查询天数 1–31，默认 7（未传 end_date 时生效）")]),
                    "limit": .object(["type": .string("integer"), "description": .string("最多返回日程条数 1–100，默认 50")]),
                ]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: false
        ) { arguments in
            let currentDate = now()
            let anchorDay: Date
            if let rawStart = arguments["start_date"]?.anyValue as? String, !rawStart.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let parsed = ScheduleISO8601.parseDay(rawStart, calendar: calendar) else {
                    return ToolReceipt(ok: false, output: "", error: "start_date 必须为 YYYY-MM-DD 格式。")
                }
                anchorDay = parsed
            } else {
                anchorDay = calendar.startOfDay(for: currentDate)
            }

            let days: Int
            if let rawEnd = arguments["end_date"]?.anyValue as? String, !rawEnd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let parsedEnd = ScheduleISO8601.parseDay(rawEnd, calendar: calendar) else {
                    return ToolReceipt(ok: false, output: "", error: "end_date 必须为 YYYY-MM-DD 格式。")
                }
                let span = (calendar.dateComponents([.day], from: anchorDay, to: parsedEnd).day ?? -1) + 1
                guard span >= 1 else {
                    return ToolReceipt(ok: false, output: "", error: "end_date 不能早于 start_date。")
                }
                days = min(31, span)
            } else {
                days = min(31, max(1, (arguments["days"]?.anyValue as? Int) ?? 7))
            }

            let limit = min(100, max(1, (arguments["limit"]?.anyValue as? Int) ?? 50))
            guard let rangeEnd = calendar.date(byAdding: .day, value: days, to: anchorDay),
                  let lastDay = calendar.date(byAdding: .day, value: days - 1, to: anchorDay) else {
                return ToolReceipt(ok: false, output: "", error: "日期范围计算失败。")
            }

            do {
                let fetched = try await reader.fetchEvents(from: anchorDay, to: rangeEnd)
                let isoDayFormatter = DateFormatter()
                isoDayFormatter.calendar = calendar
                isoDayFormatter.timeZone = calendar.timeZone
                isoDayFormatter.locale = Locale(identifier: "en_US_POSIX")
                isoDayFormatter.dateFormat = "yyyy-MM-dd"

                let startLabel = isoDayFormatter.string(from: anchorDay)
                let endLabel = isoDayFormatter.string(from: lastDay)

                if fetched.isEmpty {
                    let spanText = days == 1 ? startLabel : "\(startLabel) 至 \(endLabel)（共 \(days) 天）"
                    return ToolReceipt(ok: true, output: "\(spanText) 系统日历中没有日程。")
                }

                let hasBusyOnly = fetched.contains(where: \.isBusyOnly)
                let ordered = fetched.sorted { lhs, rhs in
                    let lBucket = max(calendar.startOfDay(for: lhs.start), anchorDay)
                    let rBucket = max(calendar.startOfDay(for: rhs.start), anchorDay)
                    if lBucket != rBucket { return lBucket < rBucket }
                    if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                    if lhs.start != rhs.start { return lhs.start < rhs.start }
                    return (lhs.title ?? "") < (rhs.title ?? "")
                }

                let displayed = Array(ordered.prefix(limit))

                let headerFormatter = DateFormatter()
                headerFormatter.calendar = calendar
                headerFormatter.timeZone = calendar.timeZone
                headerFormatter.locale = Locale(identifier: "zh_CN")
                headerFormatter.dateFormat = "yyyy-MM-dd (EEE)"

                let timeFormatter = DateFormatter()
                timeFormatter.calendar = calendar
                timeFormatter.timeZone = calendar.timeZone
                timeFormatter.locale = Locale(identifier: "zh_CN")
                timeFormatter.dateFormat = "HH:mm"

                let shortDateFormatter = DateFormatter()
                shortDateFormatter.calendar = calendar
                shortDateFormatter.timeZone = calendar.timeZone
                shortDateFormatter.locale = Locale(identifier: "zh_CN")
                shortDateFormatter.dateFormat = "MM-dd"

                let shortDateTimeFormatter = DateFormatter()
                shortDateTimeFormatter.calendar = calendar
                shortDateTimeFormatter.timeZone = calendar.timeZone
                shortDateTimeFormatter.locale = Locale(identifier: "zh_CN")
                shortDateTimeFormatter.dateFormat = "MM-dd HH:mm"

                var lines: [String] = []
                let spanText = days == 1 ? startLabel : "\(startLabel) 至 \(endLabel)"
                lines.append("系统日历（\(spanText)，共 \(fetched.count) 条）：")

                var currentBucketDay: Date?
                for event in displayed {
                    let bucketDay = max(calendar.startOfDay(for: event.start), anchorDay)
                    if currentBucketDay != bucketDay {
                        currentBucketDay = bucketDay
                        lines.append("\n\(headerFormatter.string(from: bucketDay))")
                    }

                    let timeLabel: String
                    if event.isAllDay {
                        let startDay = calendar.startOfDay(for: event.start)
                        // EventKit all-day events end at 23:59:59 of the last day;
                        // some synthetic/test sources use midnight of the next day.
                        let adjustedEnd = event.end > event.start
                            ? event.end.addingTimeInterval(-1)
                            : event.start
                        let endDay = calendar.startOfDay(for: adjustedEnd)
                        if calendar.isDate(startDay, inSameDayAs: endDay) {
                            timeLabel = "全天"
                        } else {
                            timeLabel = "全天（\(shortDateFormatter.string(from: startDay)) 至 \(shortDateFormatter.string(from: endDay))）"
                        }
                    } else if calendar.isDate(event.start, inSameDayAs: event.end) {
                        timeLabel = "\(timeFormatter.string(from: event.start))–\(timeFormatter.string(from: event.end))"
                    } else {
                        timeLabel = "\(shortDateTimeFormatter.string(from: event.start))–\(shortDateTimeFormatter.string(from: event.end))"
                    }

                    if event.isBusyOnly {
                        lines.append("- \(timeLabel) | 忙碌时段")
                    } else {
                        let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                        var row = "- \(timeLabel) | \((title?.isEmpty == false) ? title! : "未命名日程")"
                        if let loc = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
                            row += " @ \(loc)"
                        }
                        if let cal = event.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines), !cal.isEmpty {
                            row += " [\(cal)]"
                        }
                        if let rawNotes = event.notes {
                            let singleLine = rawNotes
                                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !singleLine.isEmpty {
                                let preview = singleLine.count > 80 ? String(singleLine.prefix(80)) + "…" : singleLine
                                row += " | 备注：\(preview)"
                            }
                        }
                        lines.append(row)
                    }
                }

                if fetched.count > displayed.count {
                    lines.append("\n（共 \(fetched.count) 条，已显示前 \(displayed.count) 条；可缩小日期范围查看更多）")
                }
                if hasBusyOnly {
                    lines.append("\n注：当前日历设为「仅忙碌时段」，已隐藏日程标题与地点；如需查看具体内容，可在「设置 → 日程与提醒」改为「显示详情」。")
                }

                return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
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
