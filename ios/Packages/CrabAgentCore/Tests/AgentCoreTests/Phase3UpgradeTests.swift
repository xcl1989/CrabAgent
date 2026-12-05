import AgentCore
import ContextLayer
import Foundation
import ProviderKit
import Testing
import WorkStore

@Suite("Phase 3 flywheel, notes, Office and tools tests")
struct Phase3UpgradeTests {
    @Test("ToolRegistry decodes nested arrays and objects recursively")
    func decodesNestedJSONArguments() async {
        var registry = ToolRegistry()
        registry.register(.init(
            name: "batch",
            description: "batch",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "items": .object(["type": .string("array")]),
                    "meta": .object(["type": .string("object")]),
                ]),
                "required": .array([.string("items")]),
            ])
        ) { args in
            guard case .array(let items) = args["items"],
                  case .object(let meta) = args["meta"],
                  case .bool(let dryRun) = meta["dry_run"] else {
                return ToolReceipt(ok: false, output: "", error: "bad decode")
            }
            return ToolReceipt(ok: true, output: "count=\(items.count),dry=\(dryRun)")
        })

        let receipt = await registry.execute(
            name: "batch",
            argumentsJSON: #"{"items":["a",{"k":2}],"meta":{"dry_run":true}}"#
        )
        #expect(receipt.ok)
        #expect(receipt.output == "count=2,dry=true")
    }

    @Test("web_fetch blocks localhost, RFC1918, Tailscale CGNAT and non-HTTP schemes")
    func ssrfProtectionBlocksPrivateHosts() {
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "http://localhost:5210/api")!))
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "http://127.0.0.1/secret")!))
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "http://192.168.1.1/admin")!))
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "http://10.0.0.5/internal")!))
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "http://100.64.0.10/mac")!))
        #expect(!ToolRegistry.isAllowedPublicURL(URL(string: "file:///etc/passwd")!))
        #expect(ToolRegistry.isAllowedPublicURL(URL(string: "https://example.com/article")!))
    }

    @Test("OfficeTextExtractor extracts text from stored-ZIP DOCX and XLSX")
    func extractsDocxAndXlsxText() throws {
        let docxXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            <w:p><w:r><w:t>第一段：Q1 合同条款</w:t></w:r></w:p>
            <w:p><w:r><w:t>第二段：付款周期 30 天</w:t></w:r></w:p>
          </w:body>
        </w:document>
        """
        let docxZip = makeStoredZip(["word/document.xml": Data(docxXML.utf8)])
        let docxText = try OfficeTextExtractor.extractDocx(data: docxZip)
        #expect(docxText.contains("Q1 合同条款"))
        #expect(docxText.contains("付款周期 30 天"))

        let sharedStrings = """
        <?xml version="1.0" encoding="UTF-8"?>
        <sst><si><t>项目</t></si><si><t>预算</t></si><si><t>CrabAgent</t></si></sst>
        """
        let sheet1 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <worksheet><sheetData>
          <row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row>
          <row><c t="s"><v>2</v></c><c><v>200</v></c></row>
        </sheetData></worksheet>
        """
        let xlsxZip = makeStoredZip([
            "xl/sharedStrings.xml": Data(sharedStrings.utf8),
            "xl/worksheets/sheet1.xml": Data(sheet1.utf8),
        ])
        let xlsxText = try OfficeTextExtractor.extractXlsx(data: xlsxZip)
        #expect(xlsxText.contains("项目\t预算"))
        #expect(xlsxText.contains("CrabAgent\t200"))
    }

    @Test("NoteMutations CRUD, GlobalSearch note hits, and local knowledge privacy filter")
    func notesAndLocalKnowledgeTool() async throws {
        let store = InMemoryWorkStore()
        let memories = MemoryStore()
        _ = await memories.load([
            Memory(layer: .profile, key: "role", content: "我是 iOS 产品经理", confidence: .asserted, source: .userEdit, sourceRef: "u1", allowsModelSend: true),
            Memory(layer: .profile, key: "secret", content: "我的银行卡密码是 123456", confidence: .asserted, source: .userEdit, sourceRef: "u2", allowsModelSend: false),
        ])

        let note = try await store.commit(NoteMutations.create(Note(
            title: "客户沟通纪要", body: "张总要求周五前提交 Q1 方案", tags: ["客户"], source: .voice
        )))
        let hits = GlobalSearch().search("Q1", in: await store.state, memories: await memories.all())
        #expect(hits.contains { $0.kind == .note && $0.id == note.id })

        var reg = ToolRegistry()
        reg.register(ToolRegistry.localKnowledgeTool(store: store, memories: memories))
        reg.register(ToolRegistry.readNoteTool(store: store))

        let searchReceipt = await reg.execute(name: "search_local_knowledge", argumentsJSON: #"{"query":"密码"}"#)
        #expect(!searchReceipt.output.contains("123456"))

        let noteReceipt = await reg.execute(name: "read_note", argumentsJSON: #"{"note_id":"\#(note.id)"}"#)
        #expect(noteReceipt.ok && noteReceipt.output.contains("张总要求周五前提交 Q1 方案"))
    }

    @Test("MorningBriefingService filters sensitive memories and parses insights")
    func morningBriefingPrivacyAndParsing() async {
        let safe = Memory(layer: .state, key: "proj", content: "这周在推进 Q1 预算", confidence: .asserted, source: .userEdit, sourceRef: "u", allowsModelSend: true)
        let secret = Memory(layer: .state, key: "card", content: "银行卡号 6222", confidence: .asserted, source: .userEdit, sourceRef: "u", allowsModelSend: true)
        let input = MorningBriefingService.Input(
            scheduleLines: ["10:00-11:00 预算评审"],
            openTodos: [Todo(title: "发 Q1 方案给张总", source: .voice)],
            recentConversations: [],
            recentNotes: [],
            memories: [safe, secret]
        )
        let prompt = MorningBriefingService.buildPrompt(input: input, now: .now)
        #expect(prompt.contains("推进 Q1 预算"))
        #expect(!prompt.contains("6222"))

        let transport = Phase3StubTransport(reply: """
        [{"headline":"10点评审前先发方案","rationale":"你有10点预算评审，且待办里还未发方案。","target_kind":"todo","target_id":"todo-1"}]
        """)
        let briefing = await MorningBriefingService(transport: transport).generate(input: input)
        #expect(briefing?.insights.count == 1)
        #expect(briefing?.insights.first?.targetKind == .todo)
    }

    @Test("WeeklyReviewService aggregates this week's todos and notes")
    func weeklyReviewGeneration() async throws {
        let store = InMemoryWorkStore()
        _ = try await store.commit(TodoMutations.create(Todo(title: "完成 iOS 架构升级", done: true, source: .manual, completedAt: .now)))
        _ = try await store.commit(NoteMutations.create(Note(title: "设计评审", body: "确定 Phase 3 方案", source: .voice)))

        let transport = Phase3StubTransport(reply: "## 本周完成\n- 完成 iOS 架构升级\n\n## 进行中与待跟进\n- 无\n\n## 下周计划\n- 上线 TestFlight")
        let outcome = await WeeklyReviewService(transport: transport).generate(from: await store.state)
        guard case .generated(let md, let filename) = outcome else {
            Issue.record("expected generated weekly review, got \(outcome)")
            return
        }
        #expect(md.contains("完成 iOS 架构升级"))
        #expect(filename.hasPrefix("weekly-report-"))
    }

    // MARK: - Minimal Stored-ZIP builder for unit testing OOXML

    private func makeStoredZip(_ files: [String: Data]) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        var count: UInt16 = 0

        func appendU16(_ d: inout Data, _ v: UInt16) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF))
            d.append(UInt8((v >> 24) & 0xFF))
        }

        for (name, content) in files {
            let nameData = Data(name.utf8)
            let localOffset = UInt32(archive.count)
            // Local file header
            archive.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            appendU16(&archive, 20)
            appendU16(&archive, 0)
            appendU16(&archive, 0) // stored
            appendU16(&archive, 0)
            appendU16(&archive, 0)
            appendU32(&archive, 0)
            appendU32(&archive, UInt32(content.count))
            appendU32(&archive, UInt32(content.count))
            appendU16(&archive, UInt16(nameData.count))
            appendU16(&archive, 0)
            archive.append(nameData)
            archive.append(content)

            // Central directory header
            centralDirectory.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            appendU16(&centralDirectory, 20)
            appendU16(&centralDirectory, 20)
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU32(&centralDirectory, 0)
            appendU32(&centralDirectory, UInt32(content.count))
            appendU32(&centralDirectory, UInt32(content.count))
            appendU16(&centralDirectory, UInt16(nameData.count))
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU16(&centralDirectory, 0)
            appendU32(&centralDirectory, 0)
            appendU32(&centralDirectory, localOffset)
            centralDirectory.append(nameData)
            count += 1
        }

        let cdOffset = UInt32(archive.count)
        archive.append(centralDirectory)
        // End of central directory
        archive.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        appendU16(&archive, 0)
        appendU16(&archive, 0)
        appendU16(&archive, count)
        appendU16(&archive, count)
        appendU32(&archive, UInt32(centralDirectory.count))
        appendU32(&archive, cdOffset)
        appendU16(&archive, 0)
        return archive
    }
}

private struct Phase3StubTransport: TextCompletionTransport {
    let reply: String
    func complete(_ request: TextCompletionRequest) async throws -> String { reply }
}
