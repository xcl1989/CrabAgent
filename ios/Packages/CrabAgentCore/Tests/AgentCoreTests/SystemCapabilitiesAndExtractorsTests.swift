import AgentCore
import Foundation
import ProviderKit
import Testing
import WorkStore

@Suite("System capabilities, EventKit tools, and PPTX/EML extractors")
struct SystemCapabilitiesAndExtractorsTests {
    // MARK: - Free Slots & Calendar Event Draft

    @Test("BusyBlock.freeSlots subtracts overlapping busy blocks and respects minDurationMinutes")
    func freeSlotsComputation() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func d(_ h: Int, _ m: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: h, minute: m))!
        }

        let window = DateInterval(start: d(9, 0), end: d(18, 0))
        let busy = [
            BusyBlock(start: d(10, 0), end: d(11, 30))!,
            BusyBlock(start: d(11, 0), end: d(12, 0))!,   // overlaps previous
            BusyBlock(start: d(12, 20), end: d(14, 0))!,  // leaves 20m gap (filtered out for min=30)
            BusyBlock(start: d(16, 0), end: d(17, 0))!,
        ]
        let free = BusyBlock.freeSlots(busy: busy, within: window, minDurationMinutes: 30)
        #expect(free.count == 3)
        #expect(free[0] == BusyBlock(start: d(9, 0), end: d(10, 0))!)
        #expect(free[1] == BusyBlock(start: d(14, 0), end: d(16, 0))!)
        #expect(free[2] == BusyBlock(start: d(17, 0), end: d(18, 0))!)
    }

    @Test("CalendarEventDraft validates future window, end > start, and max 7-day span")
    func calendarEventDraftValidation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let valid = CalendarEventDraft.parse(
            title: "项目对齐会",
            start: "2027-02-01T10:00:00+08:00",
            end: "2027-02-01T11:00:00+08:00",
            location: "3楼会议室",
            notes: "讨论里程碑",
            now: now
        )
        #expect(valid != nil)
        #expect(valid?.title == "项目对齐会")
        #expect(valid?.location == "3楼会议室")
        #expect(valid?.summary.contains("地点：3楼会议室") == true)

        // End before start rejected
        let reversed = CalendarEventDraft.parse(
            title: "无效会议",
            start: "2027-02-01T11:00:00+08:00",
            end: "2027-02-01T10:00:00+08:00",
            now: now
        )
        #expect(reversed == nil)

        // Past event rejected
        let past = CalendarEventDraft.parse(
            title: "历史会议",
            start: "2020-01-01T10:00:00Z",
            end: "2020-01-01T11:00:00Z",
            now: now
        )
        #expect(past == nil)
    }

    @Test("EventKit tools enforce L2 approval for writes and return privacy-safe free slots")
    @MainActor
    func eventKitToolsExecution() async {
        final class MockSchedule: CalendarWriting, ScheduleFreeSlotProviding, ReminderReading {
            var savedEvents: [CalendarEventDraft] = []
            var completedIDs: [String] = []
            var allowsModelRead: Bool = true
            var busy: [BusyBlock] = []
            var reminders: [SystemReminderItem] = [
                .init(id: "rem-1", title: "提交报销单", dueAt: Date().addingTimeInterval(3600), listName: "工作")
            ]

            func saveAuthorizedEvent(_ draft: CalendarEventDraft) throws {
                savedEvents.append(draft)
            }
            func busyBlocks(from start: Date, to end: Date) throws -> [BusyBlock] {
                busy
            }
            func fetchIncompleteReminders(limit: Int) async throws -> [SystemReminderItem] {
                Array(reminders.prefix(limit))
            }
            func completeAuthorizedReminder(id: String) async throws {
                completedIDs.append(id)
            }
        }

        let mock = MockSchedule()
        var registry = ToolRegistry()
        registry.register(ToolRegistry.createCalendarEventTool(writer: mock))
        registry.register(ToolRegistry.findFreeSlotsTool(provider: mock))
        registry.register(ToolRegistry.listSystemRemindersTool(reader: mock))
        registry.register(ToolRegistry.completeSystemReminderTool(reader: mock))

        #expect(registry.requiresApproval(name: "create_calendar_event") == true)
        #expect(registry.requiresApproval(name: "complete_system_reminder") == true)
        #expect(registry.requiresApproval(name: "find_free_slots") == false)
        #expect(registry.requiresApproval(name: "list_system_reminders") == false)

        let listReceipt = await registry.execute(name: "list_system_reminders", argumentsJSON: #"{"limit":10}"#)
        #expect(listReceipt.ok)
        #expect(listReceipt.output.contains("rem-1"))
        #expect(listReceipt.output.contains("提交报销单"))

        let completeReceipt = await registry.execute(
            name: "complete_system_reminder",
            argumentsJSON: #"{"reminder_id":"rem-1","title":"提交报销单"}"#
        )
        #expect(completeReceipt.ok)
        #expect(mock.completedIDs == ["rem-1"])

        let freeReceipt = await registry.execute(
            name: "find_free_slots",
            argumentsJSON: #"{"date":"2028-06-01","days":1,"min_minutes":60}"#
        )
        #expect(freeReceipt.ok)
        #expect(freeReceipt.output.contains("09:00–19:00"))
    }

    // MARK: - Contacts & Location Tools

    @Test("Contacts and Location tools validate arguments and format bounded results")
    @MainActor
    func contactsAndLocationTools() async {
        final class MockDevices: ContactSearching, LocationProviding {
            var isAuthorizedForContacts = true
            var isAuthorizedForLocation = true
            var cachedDisplayLabel: String? = "上海市 浦东新区"

            func searchContacts(query: String, limit: Int) async throws -> [ContactMatch] {
                [
                    ContactMatch(
                        id: "c1",
                        fullName: "张伟",
                        organization: "星辰科技",
                        phones: ["13800138000"],
                        emails: ["zhang@example.com"],
                        birthday: "05-12"
                    )
                ]
            }

            func currentLocation() async throws -> LocationSnapshot {
                LocationSnapshot(
                    city: "上海市",
                    subLocality: "浦东新区",
                    administrativeArea: "上海市",
                    country: "中国",
                    latitude: 31.230,
                    longitude: 121.474
                )
            }
        }

        let devices = MockDevices()
        var registry = ToolRegistry()
        registry.register(ToolRegistry.searchContactsTool(provider: devices))
        registry.register(ToolRegistry.currentLocationTool(provider: devices))

        let emptyQuery = await registry.execute(name: "search_contacts", argumentsJSON: #"{"query":"   "}"#)
        #expect(!emptyQuery.ok)

        let contactHit = await registry.execute(name: "search_contacts", argumentsJSON: #"{"query":"张伟"}"#)
        #expect(contactHit.ok)
        #expect(contactHit.output.contains("张伟"))
        #expect(contactHit.output.contains("zhang@example.com"))

        let locReceipt = await registry.execute(name: "get_current_location", argumentsJSON: "{}")
        #expect(locReceipt.ok)
        #expect(locReceipt.output.contains("上海市 浦东新区"))
    }

    // MARK: - PPTX & EML Extractors

    @Test("OfficeTextExtractor extracts ordered PPTX slides and speaker notes")
    func pptxExtraction() throws {
        let slide1 = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody>
            <a:p><a:r><a:t>第一页标题</a:t></a:r></a:p>
            <a:p><a:r><a:t>核心结论 A</a:t></a:r></a:p>
          </p:txBody></p:sp></p:spTree></p:cSld>
        </p:sld>
        """.utf8)
        let notes1 = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <p:notes xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody>
            <a:p><a:r><a:t>演讲者提醒：强调 Q4 增长</a:t></a:r></a:p>
          </p:txBody></p:sp></p:spTree></p:cSld>
        </p:notes>
        """.utf8)
        let slide2 = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody>
            <a:p><a:r><a:t>第二页路线图</a:t></a:r></a:p>
          </p:txBody></p:sp></p:spTree></p:cSld>
        </p:sld>
        """.utf8)

        let zip = Self.makeStoredZip([
            ("ppt/slides/slide2.xml", slide2),
            ("ppt/slides/slide1.xml", slide1),
            ("ppt/notesSlides/notesSlide1.xml", notes1),
        ])
        let text = try OfficeTextExtractor.extractPptx(data: zip)
        #expect(text.contains("## Slide 1"))
        #expect(text.contains("第一页标题"))
        #expect(text.contains("演讲者提醒：强调 Q4 增长"))
        #expect(text.contains("## Slide 2"))
        #expect(text.contains("第二页路线图"))
        let r1 = try #require(text.range(of: "## Slide 1"))
        let r2 = try #require(text.range(of: "## Slide 2"))
        #expect(r1.lowerBound < r2.lowerBound)
    }

    @Test("EmailTextExtractor decodes RFC 2047 headers and multipart EML bodies")
    func emlExtraction() {
        let subjectB64 = Data("合同审批通知".utf8).base64EncodedString()
        let raw = """
        From: =?UTF-8?B?\(Data("法务部".utf8).base64EncodedString())?= <legal@example.com>
        To: user@example.com
        Date: Tue, 15 Dec 2026 10:00:00 +0800
        Subject: =?UTF-8?B?\(subjectB64)?=
        Content-Type: multipart/alternative; boundary="b123"

        --b123
        Content-Type: text/plain; charset="utf-8"
        Content-Transfer-Encoding: base64

        \(Data("请在周五前确认新版合作协议条款。".utf8).base64EncodedString())
        --b123
        Content-Type: text/html; charset="utf-8"

        <html><body><p>HTML backup</p></body></html>
        --b123--
        """
        let extracted = EmailTextExtractor.extract(data: Data(raw.utf8))
        #expect(extracted.contains("主题：合同审批通知"))
        #expect(extracted.contains("发件人：法务部 <legal@example.com>"))
        #expect(extracted.contains("请在周五前确认新版合作协议条款。"))
    }

    @Test("VoiceNoteStructure meeting mode allows longer notes")
    func meetingModeNotesCap() {
        let longNotes = String(repeating: "纪", count: 800)
        let json = #"{"todos":[{"title":"发会议纪要"}],"people":["王总"],"questions":[],"notes":"\#(longNotes)"}"#
        let quick = VoiceNoteStructure.parse(json, maxNotesLength: 400)
        let meeting = VoiceNoteStructure.parse(json, maxNotesLength: 1200)
        #expect(quick?.notes.count == 400)
        #expect(meeting?.notes.count == 800)
    }

    @Test("AppModel.importShareBatch attaches multiple documents into one conversation")
    @MainActor
    func shareBatchImport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("crab-batch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let f1 = root.appendingPathComponent("a.txt")
        let f2 = root.appendingPathComponent("b.txt")
        try Data("第一份文档".utf8).write(to: f1)
        try Data("第二份文档".utf8).write(to: f2)

        let model = AppModel(work: InMemoryWorkStore(), container: AppContainer(root: root.appendingPathComponent("app")))
        let docs = try await model.importShareBatch(
            id: UUID(),
            title: "a.txt 等 2 份",
            items: [(f1, "a.txt"), (f2, "b.txt")]
        )
        #expect(docs.count == 2)
        #expect(model.documents.count == 2)
        #expect(model.activeConversation?.title == "分享：a.txt 等 2 份")
    }

    // Minimal uncompressed (Stored, method=0) ZIP builder for deterministic tests.
    private static func makeStoredZip(_ entries: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        func appendUInt16(_ d: inout Data, _ v: UInt16) {
            d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
        }
        func appendUInt32(_ d: inout Data, _ v: UInt32) {
            d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
        }
        for (name, payload) in entries {
            let nameData = Data(name.utf8)
            let localOffset = UInt32(out.count)
            // Local file header
            appendUInt32(&out, 0x04034B50)
            appendUInt16(&out, 20)
            appendUInt16(&out, 0)
            appendUInt16(&out, 0) // stored
            appendUInt16(&out, 0)
            appendUInt16(&out, 0)
            appendUInt32(&out, 0)
            appendUInt32(&out, UInt32(payload.count))
            appendUInt32(&out, UInt32(payload.count))
            appendUInt16(&out, UInt16(nameData.count))
            appendUInt16(&out, 0)
            out.append(nameData)
            out.append(payload)

            // Central directory header
            appendUInt32(&central, 0x02014B50)
            appendUInt16(&central, 20)
            appendUInt16(&central, 20)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt32(&central, 0)
            appendUInt32(&central, UInt32(payload.count))
            appendUInt32(&central, UInt32(payload.count))
            appendUInt16(&central, UInt16(nameData.count))
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt32(&central, 0)
            appendUInt32(&central, localOffset)
            central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        // End of Central Directory
        appendUInt32(&out, 0x06054B50)
        appendUInt16(&out, 0)
        appendUInt16(&out, 0)
        appendUInt16(&out, UInt16(entries.count))
        appendUInt16(&out, UInt16(entries.count))
        appendUInt32(&out, UInt32(central.count))
        appendUInt32(&out, cdOffset)
        appendUInt16(&out, 0)
        return out
    }
}
