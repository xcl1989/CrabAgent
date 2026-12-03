import AgentCore
import EventKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SystemSchedule: ReminderWriting {
    enum Mode: String, CaseIterable, Identifiable {
        case off, basic, detailed
        var id: Self { self }
        var title: String {
            switch self {
            case .off: "关闭"
            case .basic: "仅忙碌时段"
            case .detailed: "本机显示详情"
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
    }

    enum Failure: LocalizedError {
        case reminderNotConnected, reminderPermission, noDefaultReminderList, invalidTime, saveFailed
        var errorDescription: String? {
            switch self {
            case .reminderNotConnected: "还未连接提醒事项。先到「今天 → 记个提醒」授权，再请助手设置。"
            case .reminderPermission: "没有提醒事项权限。请在系统设置允许后再试。"
            case .noDefaultReminderList: "找不到可写的默认提醒列表。请在「提醒事项」中配置列表后再试。"
            case .invalidTime: "提醒时间已过，请选择未来的时间。"
            case .saveFailed: "没有写入提醒事项，请稍后再试。"
            }
        }
    }

    private let store = EKEventStore()
    private let defaults: UserDefaults
    private(set) var mode: Mode
    private(set) var state: CalendarState = .unconnected
    private(set) var busy: [BusyBlock] = []
    private(set) var entries: [Entry] = []
    private(set) var day = Date.now
    private(set) var requestingCalendar = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = Mode(rawValue: defaults.string(forKey: "localCalendarMode") ?? "") ?? .off
    }

    func setMode(_ mode: Mode) {
        self.mode = mode
        defaults.set(mode.rawValue, forKey: "localCalendarMode")
        refresh()
    }

    func connectCalendar() async {
        guard !requestingCalendar else { return }
        requestingCalendar = true
        defer { requestingCalendar = false }
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await store.requestFullAccessToEvents()
        }
        if mode == .off {
            setMode(.basic)
            return
        }
        refresh()
    }

    func refresh(now: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        day = now
        busy = []
        entries = []
        guard mode != .off else { state = .unconnected; return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted, .writeOnly: state = .blocked; return
        default: break
        }
        guard Self.calendarAuthorized, let interval = calendar.dateInterval(of: .day, for: now) else {
            state = .unconnected
            return
        }
        state = .ready
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        let events = store.events(matching: predicate).filter { $0.status != .canceled && $0.startDate < interval.end && $0.endDate > interval.start }
        if mode == .basic {
            busy = BusyBlock.merged(events.filter { $0.availability != .free }.compactMap {
                BusyBlock(start: $0.startDate, end: $0.endDate)
            }, within: interval)
        } else {
            entries = events.sorted { $0.startDate < $1.startDate }.map { event in
                Entry(id: "\(event.calendarItemIdentifier):\(event.startDate.timeIntervalSinceReferenceDate)",
                      start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                      title: event.title ?? "未命名日程", location: event.location,
                      attendees: event.attendees?.compactMap(\.name) ?? [])
            }
        }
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

    private static var calendarAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }
}
