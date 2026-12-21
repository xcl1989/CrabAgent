import AgentCore
import EventKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SystemSchedule: ReminderWriting, CalendarWriting, CalendarReading, ScheduleFreeSlotProviding, ReminderReading {
    enum Mode: String, CaseIterable, Identifiable {
        case off, basic, detailed
        var id: Self { self }
        var title: String {
            switch self {
            case .off: "关闭"
            case .basic: "仅忙碌时段"
            case .detailed: "显示详情"
            }
        }
    }

    enum Horizon: Int, CaseIterable, Identifiable {
        case today = 1
        case threeDays = 3
        case sevenDays = 7

        var id: Self { self }
        var title: String {
            switch self {
            case .today: "今天"
            case .threeDays: "3 天"
            case .sevenDays: "7 天"
            }
        }
    }

    enum CalendarState: Equatable { case unconnected, blocked, ready }

    struct Entry: Identifiable, Equatable {
        let id: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let title: String
        let location: String?
        let attendees: [String]
        let notes: String?

        init(
            id: String,
            start: Date,
            end: Date,
            isAllDay: Bool,
            title: String,
            location: String?,
            attendees: [String],
            notes: String? = nil
        ) {
            self.id = id
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
            self.title = title
            self.location = location
            self.attendees = attendees
            self.notes = notes
        }
    }

    struct DayBucket: Identifiable, Equatable {
        let date: Date
        let isToday: Bool
        let busy: [BusyBlock]
        let entries: [Entry]

        var id: Date { date }
        var isEmpty: Bool { busy.isEmpty && entries.isEmpty }
    }

    /// Raw event snapshot decoupled from EKEvent so multi-day grouping and
    /// privacy filtering can be unit-tested without EventKit permissions.
    struct RawEvent: Equatable {
        let id: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let title: String
        let location: String?
        let attendees: [String]
        let notes: String?
        let isFree: Bool
        let calendarName: String?

        init(
            id: String,
            start: Date,
            end: Date,
            isAllDay: Bool,
            title: String,
            location: String?,
            attendees: [String],
            notes: String?,
            isFree: Bool,
            calendarName: String? = nil
        ) {
            self.id = id
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
            self.title = title
            self.location = location
            self.attendees = attendees
            self.notes = notes
            self.isFree = isFree
            self.calendarName = calendarName
        }
    }

    enum Failure: LocalizedError {
        case reminderNotConnected, reminderPermission, reminderReadDisabled, reminderNotFound
        case noDefaultReminderList, invalidTime, saveFailed
        case calendarNotConnected, calendarPermission, noDefaultCalendar, invalidEventRange
        var errorDescription: String? {
            switch self {
            case .reminderNotConnected: "还未连接提醒事项。先在「设置 → 日程与提醒」授权，再请助手操作。"
            case .reminderPermission: "没有提醒事项权限。请在系统设置允许后再试。"
            case .reminderReadDisabled: "尚未开启「允许助手读取系统提醒事项」。请前往「设置 → 日程与提醒」开启。"
            case .reminderNotFound: "在系统提醒事项中找不到这条提醒，可能已被删除或完成。"
            case .noDefaultReminderList: "找不到可写的默认提醒列表。请在「提醒事项」中配置列表后再试。"
            case .invalidTime: "提醒时间已过，请选择未来的时间。"
            case .saveFailed: "保存失败，请稍后再试。"
            case .calendarNotConnected: "还未连接系统日历。请先在「设置 → 日程与提醒」开启日历。"
            case .calendarPermission: "没有日历权限。请在系统设置允许 CrabAgent 访问日历后再试。"
            case .noDefaultCalendar: "找不到可写的默认日历。请在系统「日历」中配置默认账户后再试。"
            case .invalidEventRange: "日程起止时间无效。"
            }
        }
    }

    private let store = EKEventStore()
    private let defaults: UserDefaults
    private(set) var mode: Mode
    private(set) var horizon: Horizon
    private(set) var state: CalendarState = .unconnected
    /// Opt-in toggle allowing the assistant to read & complete iOS Reminders.
    private(set) var allowsReminderRead: Bool
    var allowsModelRead: Bool { allowsReminderRead }
    private(set) var reminderAccessState: CalendarState = .unconnected
    private(set) var busy: [BusyBlock] = []
    private(set) var entries: [Entry] = []
    /// Multi-day schedule buckets starting at today (up to 7 days).
    private(set) var days: [DayBucket] = []
    /// Events in the next 24 h that carry a title (detailed mode only).
    private(set) var upcoming: [Entry] = []
    /// Bumped on every `refresh()` so observers recompute suggestions when
    /// the calendar data (not just the mode) changes.
    private(set) var dataRevision = 0
    private(set) var day = Date.now
    private(set) var requestingCalendar = false

    static let maxLookaheadDays = Horizon.sevenDays.rawValue
    private static let horizonKey = "localCalendarHorizonDays"
    private static let reminderReadKey = "allowSystemReminderRead"

    var visibleDays: [DayBucket] {
        Array(days.prefix(horizon.rawValue))
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedHorizon = defaults.integer(forKey: Self.horizonKey)
        self.horizon = Horizon(rawValue: savedHorizon) ?? .threeDays
        self.allowsReminderRead = defaults.bool(forKey: Self.reminderReadKey)
        #if DEBUG
        if let forced = ProcessInfo.processInfo.environment["UITEST_CALENDAR_MODE"],
           let forcedMode = Mode(rawValue: forced) {
            mode = forcedMode
            defaults.set(forced, forKey: "localCalendarMode")
            refreshReminderAccessState()
            return
        }
        #endif
        mode = Mode(rawValue: defaults.string(forKey: "localCalendarMode") ?? "") ?? .off
        refreshReminderAccessState()
    }

    func setAllowsReminderRead(_ enabled: Bool) {
        allowsReminderRead = enabled
        defaults.set(enabled, forKey: Self.reminderReadKey)
        refreshReminderAccessState()
    }

    func connectRemindersForRead() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
            _ = try? await store.requestFullAccessToReminders()
        }
        refreshReminderAccessState()
        let ok = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        setAllowsReminderRead(ok)
        return ok
    }

    func refreshReminderAccessState() {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: reminderAccessState = .ready
        case .denied, .restricted, .writeOnly: reminderAccessState = .blocked
        default: reminderAccessState = .unconnected
        }
    }

    func setMode(_ mode: Mode) {
        self.mode = mode
        defaults.set(mode.rawValue, forKey: "localCalendarMode")
        refresh()
    }

    func setHorizon(_ horizon: Horizon) {
        self.horizon = horizon
        defaults.set(horizon.rawValue, forKey: Self.horizonKey)
    }

    func connectCalendar() async {
        guard !requestingCalendar else { return }
        requestingCalendar = true
        defer { requestingCalendar = false }
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await store.requestFullAccessToEvents()
        }
        if mode == .off {
            setMode(.detailed)
            return
        }
        refresh()
    }

    func refresh(now: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        day = now
        busy = []
        entries = []
        days = []
        upcoming = []
        dataRevision &+= 1
        guard mode != .off else { state = .unconnected; return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted, .writeOnly: state = .blocked; return
        default: break
        }
        guard Self.calendarAuthorized,
              let firstDay = calendar.dateInterval(of: .day, for: now),
              let rangeEnd = calendar.date(byAdding: .day, value: Self.maxLookaheadDays, to: firstDay.start) else {
            state = .unconnected
            return
        }
        state = .ready
        let predicate = store.predicateForEvents(withStart: firstDay.start, end: rangeEnd, calendars: nil)
        let rawEvents = store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.startDate < rangeEnd && ($0.endDate > firstDay.start || $0.startDate >= firstDay.start) }
            .map { event in
                RawEvent(
                    id: "\(event.calendarItemIdentifier):\(event.startDate.timeIntervalSinceReferenceDate)",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    title: event.title ?? "未命名日程",
                    location: event.location,
                    attendees: event.attendees?.compactMap(\.name) ?? [],
                    notes: event.notes,
                    isFree: event.availability == .free
                )
            }
        let buckets = Self.groupIntoDays(
            rawEvents: rawEvents,
            mode: mode,
            now: now,
            dayCount: Self.maxLookaheadDays,
            calendar: calendar
        )
        days = buckets
        busy = buckets.first?.busy ?? []
        entries = buckets.first?.entries ?? []

        if mode == .detailed {
            let upcomingEnd = now.addingTimeInterval(24 * 3600)
            upcoming = rawEvents
                .filter { $0.start < upcomingEnd && $0.end > now && !$0.isAllDay }
                .sorted { $0.start < $1.start }
                .map {
                    Entry(
                        id: $0.id,
                        start: $0.start,
                        end: $0.end,
                        isAllDay: false,
                        title: $0.title,
                        location: $0.location,
                        attendees: $0.attendees,
                        notes: $0.notes
                    )
                }
        }
    }

    nonisolated static func groupIntoDays(
        rawEvents: [RawEvent],
        mode: Mode,
        now: Date,
        dayCount: Int,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [DayBucket] {
        guard mode != .off,
              dayCount > 0,
              let firstDay = calendar.dateInterval(of: .day, for: now) else {
            return []
        }
        var buckets: [DayBucket] = []
        buckets.reserveCapacity(dayCount)
        for offset in 0..<dayCount {
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay.start),
                  let interval = calendar.dateInterval(of: .day, for: date) else {
                continue
            }
            let dayEvents = rawEvents.filter { event in
                event.start < interval.end && (event.end > interval.start || (event.end == event.start && event.start >= interval.start))
            }
            if mode == .basic {
                let blocks = BusyBlock.merged(
                    dayEvents.filter { !$0.isFree }.compactMap { BusyBlock(start: $0.start, end: $0.end) },
                    within: interval
                )
                buckets.append(DayBucket(date: interval.start, isToday: offset == 0, busy: blocks, entries: []))
            } else {
                let entries = dayEvents
                    .sorted { lhs, rhs in
                        if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                        if lhs.start != rhs.start { return lhs.start < rhs.start }
                        return lhs.title < rhs.title
                    }
                    .map { event in
                        Entry(
                            id: "\(event.id)@\(offset)",
                            start: event.start,
                            end: event.end,
                            isAllDay: event.isAllDay,
                            title: event.title,
                            location: event.location,
                            attendees: event.attendees,
                            notes: event.notes
                        )
                    }
                buckets.append(DayBucket(date: interval.start, isToday: offset == 0, busy: [], entries: entries))
            }
        }
        return buckets
    }

    func addReminderFromUI(_ draft: ReminderDraft) async throws {
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
            _ = try await store.requestFullAccessToReminders()
        }
        try saveAuthorized(draft)
    }

    func saveAuthorized(_ draft: ReminderDraft) throws {
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { throw Failure.reminderNotConnected }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { throw Failure.reminderPermission }
        guard draft.due > .now else { throw Failure.invalidTime }
        guard let list = store.defaultCalendarForNewReminders(), list.allowsContentModifications else {
            throw Failure.noDefaultReminderList
        }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = draft.title
        var calendar = Calendar.current
        calendar.timeZone = .current
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: draft.due)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        reminder.dueDateComponents = components
        reminder.addAlarm(EKAlarm(absoluteDate: draft.due))
        do { try store.save(reminder, commit: true) }
        catch { throw Failure.saveFailed }
    }

    // MARK: - Calendar Writing & Privacy-Safe Free Slots

    func saveAuthorizedEvent(_ draft: CalendarEventDraft) throws {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined { throw Failure.calendarNotConnected }
        guard status == .fullAccess || status == .writeOnly else { throw Failure.calendarPermission }
        guard draft.end > draft.start else { throw Failure.invalidEventRange }
        guard let calendar = store.defaultCalendarForNewEvents, calendar.allowsContentModifications else {
            throw Failure.noDefaultCalendar
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.isAllDay
        event.location = draft.location
        event.notes = draft.notes
        if !draft.isAllDay {
            event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
        }
        do {
            try store.save(event, span: .thisEvent, commit: true)
            refresh()
        } catch {
            throw Failure.saveFailed
        }
    }

    func busyBlocks(from start: Date, to end: Date) throws -> [BusyBlock] {
        guard mode != .off else { throw Failure.calendarNotConnected }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined { throw Failure.calendarNotConnected }
        guard status == .fullAccess else { throw Failure.calendarPermission }
        guard end > start else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let blocks = store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.availability != .free && !$0.isAllDay }
            .compactMap { BusyBlock(start: $0.startDate, end: $0.endDate) }
        return BusyBlock.merged(blocks, within: DateInterval(start: start, end: end))
    }

    func fetchEvents(from start: Date, to end: Date) throws -> [CalendarEventItem] {
        guard mode != .off else { throw Failure.calendarNotConnected }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined { throw Failure.calendarNotConnected }
        guard status == .fullAccess else { throw Failure.calendarPermission }
        guard end > start else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let rawEvents = store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.startDate < end && ($0.endDate > start || ($0.endDate == $0.startDate && $0.startDate >= start)) }
            .map { event in
                RawEvent(
                    id: "\(event.calendarItemIdentifier):\(event.startDate.timeIntervalSinceReferenceDate)",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    title: event.title ?? "未命名日程",
                    location: event.location,
                    attendees: event.attendees?.compactMap(\.name) ?? [],
                    notes: event.notes,
                    isFree: event.availability == .free,
                    calendarName: event.calendar?.title
                )
            }
        return Self.projectEvents(rawEvents: rawEvents, mode: mode)
    }

    nonisolated static func projectEvents(rawEvents: [RawEvent], mode: Mode) -> [CalendarEventItem] {
        switch mode {
        case .off:
            return []
        case .basic:
            return rawEvents
                .filter { !$0.isFree }
                .map { event in
                    CalendarEventItem(
                        id: event.id,
                        title: nil,
                        start: event.start,
                        end: event.end,
                        isAllDay: event.isAllDay,
                        location: nil,
                        calendarName: nil,
                        notes: nil,
                        isBusyOnly: true
                    )
                }
        case .detailed:
            return rawEvents.map { event in
                CalendarEventItem(
                    id: event.id,
                    title: event.title,
                    start: event.start,
                    end: event.end,
                    isAllDay: event.isAllDay,
                    location: event.location,
                    calendarName: event.calendarName,
                    notes: event.notes,
                    isBusyOnly: false
                )
            }
        }
    }

    // MARK: - Opt-in System Reminder Reading & Completion

    func fetchIncompleteReminders(limit: Int) async throws -> [SystemReminderItem] {
        guard allowsReminderRead else { throw Failure.reminderReadDisabled }
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if status == .notDetermined { throw Failure.reminderNotConnected }
        guard status == .fullAccess else { throw Failure.reminderPermission }
        let fetched = await Self.fetchIncompleteRemindersOffMain(storeBox: EventStoreBox(store))
        let sorted = fetched.sorted { lhs, rhs in
            switch (lhs.dueAt, rhs.dueAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.title < rhs.title
            }
        }
        return Array(sorted.prefix(max(1, limit)))
    }

    private final class EventStoreBox: @unchecked Sendable {
        let store: EKEventStore
        init(_ store: EKEventStore) { self.store = store }
    }

    /// `nonisolated` on purpose: EventKit invokes `fetchReminders`'s completion
    /// handler on `com.apple.eventkit.reminders.search`. Inside a `@MainActor`
    /// method both the completion closure and nested `.map` closures inherit
    /// main-actor isolation and crash in Swift 6's runtime executor check
    /// (`_dispatch_assert_queue_fail`).
    private nonisolated static func fetchIncompleteRemindersOffMain(
        storeBox: EventStoreBox
    ) async -> [SystemReminderItem] {
        let store = storeBox.store
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).map { r -> SystemReminderItem in
                    let due: Date? = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                    return SystemReminderItem(
                        id: r.calendarItemIdentifier,
                        title: r.title ?? "未命名提醒",
                        dueAt: due,
                        listName: r.calendar?.title ?? "",
                        notes: r.notes
                    )
                }
                continuation.resume(returning: items)
            }
        }
    }

    func completeAuthorizedReminder(id: String) async throws {
        guard allowsReminderRead else { throw Failure.reminderReadDisabled }
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if status == .notDetermined { throw Failure.reminderNotConnected }
        guard status == .fullAccess else { throw Failure.reminderPermission }
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let item = store.calendarItem(withIdentifier: trimmed) as? EKReminder else {
            throw Failure.reminderNotFound
        }
        item.isCompleted = true
        item.completionDate = Date()
        do {
            try store.save(item, commit: true)
        } catch {
            throw Failure.saveFailed
        }
    }

    #if DEBUG
    /// UI-test hook: clear earlier seeds, then write one event ~40 min out.
    /// Runs as a single task so cleanup and seed are strictly ordered.
    func seedDebugEvent(title: String, clearingFirst: Bool) {
        let eventStore = store
        Task { @MainActor in
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                _ = try? await eventStore.requestFullAccessToEvents()
            }
            if clearingFirst {
                let predicate = eventStore.predicateForEvents(withStart: .now.addingTimeInterval(-86_400), end: .now.addingTimeInterval(3 * 86_400), calendars: nil)
                for old in eventStore.events(matching: predicate) where old.title?.hasPrefix("评审建议") == true {
                    _ = try? eventStore.remove(old, span: .thisEvent, commit: true)
                }
            }
            guard let calendar = eventStore.defaultCalendarForNewEvents else { refresh(); return }
            let ekEvent = EKEvent(eventStore: eventStore)
            ekEvent.calendar = calendar
            ekEvent.title = title
            ekEvent.startDate = .now.addingTimeInterval(40 * 60)
            ekEvent.endDate = .now.addingTimeInterval(100 * 60)
            do { try eventStore.save(ekEvent, span: .thisEvent, commit: true) } catch { print("seed failed: \(error)") }
            refresh()
        }
    }
    #endif

    private static var calendarAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }
}
