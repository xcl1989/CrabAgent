import Foundation
import Testing
@testable import CrabAgent

@Suite("SystemSchedule multi-day grouping and persistence")
struct SystemScheduleTests {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("Horizon defaults to threeDays and persists changes")
    @MainActor
    func horizonPersistence() {
        let suite = "schedule-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let schedule = SystemSchedule(defaults: defaults)
        #expect(schedule.horizon == .threeDays)

        schedule.setHorizon(.sevenDays)
        #expect(schedule.horizon == .sevenDays)

        let reopened = SystemSchedule(defaults: defaults)
        #expect(reopened.horizon == .sevenDays)
    }

    @Test("Detailed mode groups events across multiple days, keeps all-day first, and splits multi-day spans")
    func detailedMultiDayGrouping() {
        let now = date(2026, 12, 8, 9, 0)
        let events: [SystemSchedule.RawEvent] = [
            .init(
                id: "e1",
                start: date(2026, 12, 8, 14, 0),
                end: date(2026, 12, 8, 15, 0),
                isAllDay: false,
                title: "产品评审",
                location: "3楼会议室",
                attendees: ["张三"],
                notes: "带方案",
                isFree: false
            ),
            .init(
                id: "e2",
                start: date(2026, 12, 8, 0, 0),
                end: date(2026, 12, 8, 23, 59),
                isAllDay: true,
                title: "版本冻结日",
                location: nil,
                attendees: [],
                notes: nil,
                isFree: false
            ),
            .init(
                id: "e3",
                start: date(2026, 12, 9, 22, 0),
                end: date(2026, 12, 10, 2, 0),
                isAllDay: false,
                title: "跨天发布值守",
                location: nil,
                attendees: [],
                notes: nil,
                isFree: false
            ),
        ]

        let buckets = SystemSchedule.groupIntoDays(
            rawEvents: events,
            mode: .detailed,
            now: now,
            dayCount: 4,
            calendar: utcCalendar
        )

        #expect(buckets.count == 4)
        #expect(buckets[0].isToday)
        #expect(buckets[0].entries.map(\.title) == ["版本冻结日", "产品评审"])
        #expect(buckets[0].busy.isEmpty)

        #expect(!buckets[1].isToday)
        #expect(buckets[1].entries.map(\.title) == ["跨天发布值守"])
        #expect(buckets[2].entries.map(\.title) == ["跨天发布值守"])
        #expect(buckets[3].isEmpty)
    }

    @Test("Basic mode hides titles, skips free events, and clips busy slots per day")
    func basicMultiDayPrivacyAndClipping() {
        let now = date(2026, 12, 8, 9, 0)
        let events: [SystemSchedule.RawEvent] = [
            .init(
                id: "free",
                start: date(2026, 12, 8, 10, 0),
                end: date(2026, 12, 8, 11, 0),
                isAllDay: false,
                title: "空闲提醒",
                location: nil,
                attendees: [],
                notes: nil,
                isFree: true
            ),
            .init(
                id: "span",
                start: date(2026, 12, 8, 22, 0),
                end: date(2026, 12, 9, 3, 0),
                isAllDay: false,
                title: "保密会议",
                location: "A1",
                attendees: ["李四"],
                notes: "机密",
                isFree: false
            ),
        ]

        let buckets = SystemSchedule.groupIntoDays(
            rawEvents: events,
            mode: .basic,
            now: now,
            dayCount: 3,
            calendar: utcCalendar
        )

        #expect(buckets.count == 3)
        for bucket in buckets {
            #expect(bucket.entries.isEmpty)
        }
        #expect(buckets[0].busy.count == 1)
        #expect(buckets[0].busy[0].start == date(2026, 12, 8, 22, 0))
        #expect(buckets[0].busy[0].end == date(2026, 12, 9, 0, 0))

        #expect(buckets[1].busy.count == 1)
        #expect(buckets[1].busy[0].start == date(2026, 12, 9, 0, 0))
        #expect(buckets[1].busy[0].end == date(2026, 12, 9, 3, 0))

        #expect(buckets[2].isEmpty)
    }

    @Test("Day section titles label today, tomorrow, day after, and later days")
    @MainActor
    func daySectionTitleFormatting() {
        let anchor = date(2026, 12, 8, 9, 0)
        #expect(TodayView.formatDaySectionTitle(date(2026, 12, 8, 0, 0), relativeTo: anchor, calendar: utcCalendar).hasPrefix("今天 · "))
        #expect(TodayView.formatDaySectionTitle(date(2026, 12, 9, 0, 0), relativeTo: anchor, calendar: utcCalendar).hasPrefix("明天 · "))
        #expect(TodayView.formatDaySectionTitle(date(2026, 12, 10, 0, 0), relativeTo: anchor, calendar: utcCalendar).hasPrefix("后天 · "))
        let later = TodayView.formatDaySectionTitle(date(2026, 12, 11, 0, 0), relativeTo: anchor, calendar: utcCalendar)
        #expect(!later.hasPrefix("今天") && !later.hasPrefix("明天") && !later.hasPrefix("后天"))
    }

    @Test("projectEvents respects off, basic (redacted), and detailed privacy modes")
    func projectEventsPrivacyModes() {
        let events: [SystemSchedule.RawEvent] = [
            .init(
                id: "free-1",
                start: date(2026, 12, 18, 9, 0),
                end: date(2026, 12, 18, 10, 0),
                isAllDay: false,
                title: "可选分享",
                location: "线上",
                attendees: [],
                notes: "可选参加",
                isFree: true,
                calendarName: "工作"
            ),
            .init(
                id: "busy-1",
                start: date(2026, 12, 18, 14, 0),
                end: date(2026, 12, 18, 15, 0),
                isAllDay: false,
                title: "季度评审",
                location: "A栋 301",
                attendees: ["王五"],
                notes: "带财务数据",
                isFree: false,
                calendarName: "工作"
            ),
        ]

        #expect(SystemSchedule.projectEvents(rawEvents: events, mode: .off).isEmpty)

        let basic = SystemSchedule.projectEvents(rawEvents: events, mode: .basic)
        #expect(basic.count == 1)
        #expect(basic[0].id == "busy-1")
        #expect(basic[0].isBusyOnly == true)
        #expect(basic[0].title == nil)
        #expect(basic[0].location == nil)
        #expect(basic[0].notes == nil)
        #expect(basic[0].calendarName == nil)

        let detailed = SystemSchedule.projectEvents(rawEvents: events, mode: .detailed)
        #expect(detailed.count == 2)
        #expect(detailed[1].isBusyOnly == false)
        #expect(detailed[1].title == "季度评审")
        #expect(detailed[1].location == "A栋 301")
        #expect(detailed[1].calendarName == "工作")
        #expect(detailed[1].notes == "带财务数据")
    }
}
