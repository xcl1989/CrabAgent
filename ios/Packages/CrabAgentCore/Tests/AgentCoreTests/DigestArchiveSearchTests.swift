import Foundation
import Testing

@testable import AgentCore
import ContextLayer
import ProviderKit
import WorkStore

// MARK: - Helpers

private func msg(_ conv: String, _ role: ConversationMessage.Role, _ text: String) -> ConversationMessage {
    ConversationMessage(conversationID: conv, seq: 0, role: role, content: text)
}

/// Thread-safe scripted transport for side passes.
private final class ScriptedText: TextCompletionTransport, @unchecked Sendable {
    private let box = DigestRequestBox()
    let reply: String
    let error: (any Error)?
    init(_ reply: String, error: (any Error)? = nil) { self.reply = reply; self.error = error }
    func complete(_ request: TextCompletionRequest) async throws -> String {
        box.record(request)
        if let error { throw error }
        return reply
    }
    var requests: [TextCompletionRequest] { box.all }
}

/// Locking happens inside synchronous methods only (Swift 6 forbids
/// `NSLock.lock()` from async contexts).
private final class DigestRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [TextCompletionRequest] = []
    func record(_ r: TextCompletionRequest) { lock.lock(); seen.append(r); lock.unlock() }
    var all: [TextCompletionRequest] { lock.lock(); defer { lock.unlock() }; return seen }
}

private func makeDigestWork(_ kind: StoreKind) throws -> any WorkStoreProtocol {
    switch kind {
    case .memory: return InMemoryWorkStore()
    case .sqlite: return try SQLiteWorkStore(path: "", inMemory: true)
    }
}

private struct NoProvider: Error {}

// MARK: - DocumentDigest

@Test("digest parsing tolerates fences, clips length, drops empty points")
func digestParsing() {
    let fenced = """
    ```json
    {"summary":"一份关于 Q1 预算的会议纪要","points":["先出方案再谈预算"," 下周和李经理对接口文档 ", "", 42]}
    ```
    """
    let out = DocumentDigest.parse(fenced)
    #expect(out?.summary == "一份关于 Q1 预算的会议纪要")
    #expect(out?.points == ["先出方案再谈预算", "下周和李经理对接口文档"])
    #expect(out?.text == "一份关于 Q1 预算的会议纪要\n先出方案再谈预算\n下周和李经理对接口文档")
    #expect(out?.preview == "一份关于 Q1 预算的会议纪要")

    let long = DocumentDigest.parse("{\"summary\":\"\(String(repeating: "长", count: 200))\",\"points\":[]}")
    #expect(long?.summary.count == 80)
    #expect(DocumentDigest.parse("not json") == nil)
    #expect(DocumentDigest.parse("{\"summary\":\"  \",\"points\":[\"x\"]}") == nil, "blank summary is a failure")
}

@Test("digest prompt carries only the document text and clips from the front")
func digestPromptBoundary() {
    let prompt = DocumentDigest.userPrompt(displayName: "合同.pdf", text: "甲方乙方\n" + String(repeating: "条款", count: 10_000))
    #expect(prompt.hasPrefix("文件：合同.pdf\n\n甲方乙方"))
    #expect(prompt.hasSuffix("…[已截断]"))
    #expect(prompt.count < 7_000)
}

@Test("digest service: empty text → .empty without a model call; no provider → .noProvider")
func digestServiceShortCircuits() async {
    let transport = ScriptedText("{\"summary\":\"x\",\"points\":[]}")
    let service = DocumentDigestService(transport: transport)
    #expect(await service.generate(displayName: "a.txt", text: "   \n") == .empty)
    #expect(await DocumentDigestService(transport: nil).generate(displayName: "a.txt", text: "body") == .noProvider)
    #expect(transport.requests.isEmpty)
}

@Test("digest service maps provider failure and malformed output")
func digestServiceFailures() async {
    let failing = DocumentDigestService(transport: ScriptedText("", error: NoProvider()))
    if case .failed = await failing.generate(displayName: "a", text: "body") {} else { Issue.record("expected .failed") }
    let malformed = DocumentDigestService(transport: ScriptedText("garbage"))
    #expect(await malformed.generate(displayName: "a", text: "body") == .failed("empty"))
}

// MARK: - AppModel.digestDocument

@MainActor
func digestDocumentPersists() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let model = AppModel(container: container)
    await model.bootstrapConversations()
    let file = root.appendingPathComponent("note.txt")
    try Data("付款周期是 30 天".utf8).write(to: file)
    let doc = try await model.importDocument(from: file)

    let transport = ScriptedText("{\"summary\":\"合同付款条款\",\"points\":[\"确认 30 天付款周期\"]}")
    let outcome = await model.digestDocument(doc, transport: transport)
    #expect(outcome?.preview == "合同付款条款")
    #expect(model.documents.first?.autoSummary == "合同付款条款\n确认 30 天付款周期")
    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.userPrompt.contains("付款周期是 30 天") == true)

    // Second call without force is a no-op.
    _ = await model.digestDocument(doc, transport: transport)
    #expect(transport.requests.count == 1)

    // Reopen: the summary is on disk (SQLite via the container, like the real app).
    let reopened = AppModel(container: AppContainer(root: root))
    await reopened.bootstrapConversations()
    #expect(reopened.activeConversationID == model.activeConversationID)
    #expect(reopened.documents.first?.autoSummary == "合同付款条款\n确认 30 天付款周期")
}

@Test("digestDocument skips documents with no readable text and never calls the model")
@MainActor
func digestDocumentSkipsEmpty() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let container = AppContainer(root: root)
    let model = AppModel(work: try makeDigestWork(.memory), container: container)
    await model.bootstrapConversations()
    let file = root.appendingPathComponent("empty.txt")
    try Data("".utf8).write(to: file)
    let doc = try await model.importDocument(from: file)
    let transport = ScriptedText("{\"summary\":\"x\",\"points\":[]}")
    #expect(await model.digestDocument(doc, transport: transport) == nil)
    #expect(transport.requests.isEmpty)
    #expect(model.documents.first?.autoSummary == nil)
}

// MARK: - ConversationArchiver

@Test("archive writes summary and tags, advances the cursor, and leaves the title alone", arguments: [StoreKind.memory, StoreKind.sqlite])
func archiveWritesAndAdvances(_ kind: StoreKind) async throws {
    let store = try makeDigestWork(kind)
    let c = try await store.commit(ConversationMutations.create(title: "帮我整理预算", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, .user, "帮我整理预算"),
        msg(c.id, .assistant, "好的，Q1 大概 200 万。"),
        msg(c.id, .user, "先出方案"),
    ], now: Date()))
    let transport = ScriptedText("{\"summary\":\"整理 Q1 预算并决定先出方案\",\"tags\":[\"#预算\",\"Q1\",\"预算\",\"这是一个很长很长很长很长很长很长的标签\"]}")
    let archiver = ConversationArchiver(store: store, transport: transport)
    #expect(await archiver.run(conversationID: c.id))
    let stored = try await store.read { $0.conversations[c.id] }
    #expect(stored?.summary == "整理 Q1 预算并决定先出方案")
    #expect(stored?.tags == ["预算", "Q1"], "leading # is stripped, duplicates dropped, over-long tags dropped")
    #expect(stored?.archiveCursor == 3)
    #expect(stored?.title == "帮我整理预算", "the user's title is never rewritten by the archiver")
    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.userPrompt.contains("好的，Q1 大概 200 万。") == true)
    #expect(transport.requests.first?.userPrompt.contains("只输出 JSON 对象") == true)

    // Nothing new → no second model call.
    #expect(await archiver.run(conversationID: c.id) == false)
    #expect(transport.requests.count == 1)
    #expect(try await store.read { $0.conversationsPendingArchive().isEmpty } == true)
}

@Test("archive skips short conversations and tolerates a failing model")
func archiveSkipsAndFails() async throws {
    let store = try makeDigestWork(.memory)
    let short = try await store.commit(ConversationMutations.create(title: "短", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: short.id, messages: [msg(short.id, .user, "就一句")], now: Date()))
    let transport = ScriptedText("{\"summary\":\"x\",\"tags\":[]}")
    let archiver = ConversationArchiver(store: store, transport: transport)
    #expect(await archiver.run(conversationID: short.id) == false)
    #expect(transport.requests.isEmpty, "one user message is not worth a call")

    let long = try await store.commit(ConversationMutations.create(title: "长", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: long.id, messages: [
        msg(long.id, .user, "一"), msg(long.id, .assistant, "二"), msg(long.id, .user, "三"),
    ], now: Date()))
    let failing = ConversationArchiver(store: store, transport: ScriptedText("", error: NoProvider()))
    #expect(await failing.run(conversationID: long.id) == false)
    #expect(try await store.read { $0.conversations[long.id]?.archiveCursor } == 0, "cursor does not move on failure")
    #expect(try await store.read { $0.conversations[long.id]?.summary } == nil)

    let malformed = ConversationArchiver(store: store, transport: ScriptedText("nope"))
    #expect(await malformed.run(conversationID: long.id) == false)
}

@Test("archive parsing handles fences and missing tags")
func archiveParsing() {
    let out = ConversationArchiver.parse("```json\n{\"summary\":\"ok\"}\n```")
    #expect(out?.summary == "ok")
    #expect(out?.tags == [])
    #expect(ConversationArchiver.parse("{\"tags\":[\"a\"]}") == nil)
    #expect(ConversationArchiver.parse("[]") == nil)
}

@Test("archive re-summarises after new messages arrive", arguments: [StoreKind.memory, StoreKind.sqlite])
func archiveReRuns(_ kind: StoreKind) async throws {
    let store = try makeDigestWork(kind)
    let c = try await store.commit(ConversationMutations.create(title: "t", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, .user, "一"), msg(c.id, .assistant, "二"), msg(c.id, .user, "三"),
    ], now: Date()))
    let transport = ScriptedText("{\"summary\":\"第一版\",\"tags\":[\"a\"]}")
    let archiver = ConversationArchiver(store: store, transport: transport)
    _ = await archiver.run(conversationID: c.id)
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [msg(c.id, .user, "四")], now: Date()))
    let report = await archiver.runAll()
    #expect(report.archived == 1)
    #expect(try await store.read { $0.conversations[c.id]?.archiveCursor } == 4)
    #expect(transport.requests.count == 2)
    #expect(transport.requests.last?.userPrompt.contains("四") == true, "the whole transcript is sent, not just the tail")
}

// MARK: - Model compatibility

@Test("a P2 database without summary/tags/archiveCursor/autoSummary still decodes")
func legacyRowsDecode() throws {
    let legacyConversation = """
    {"id":"conv-x","title":"旧对话","lastMessageSeq":2,"lastActiveAt":0,"archived":false,"documentIDs":["d1"],"memoryExtractionCursor":0,"createdAt":0}
    """
    let decoder = JSONDecoder()
    let conversation = try decoder.decode(Conversation.self, from: Data(legacyConversation.utf8))
    #expect(conversation.summary == nil)
    #expect(conversation.tags == [])
    #expect(conversation.archiveCursor == 0)
    #expect(conversation.followUp == nil)

    let legacyDocument = """
    {"id":"d1","conversationID":"conv-x","displayName":"a.pdf","relativePath":"Imports/d1.pdf","textDigest":"x","byteCount":1,"importedAt":0}
    """
    let document = try decoder.decode(ImportedDocument.self, from: Data(legacyDocument.utf8))
    #expect(document.autoSummary == nil)
}

@Test("legacy dates decode with the store's ISO strategy")
func legacyRowsDecodeWithStoreStrategy() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let json = """
    {"id":"conv-x","title":"旧","lastMessageSeq":0,"lastActiveAt":"2026-01-01T00:00:00Z","archived":false,"documentIDs":[],"memoryExtractionCursor":0,"createdAt":"2026-01-01T00:00:00Z"}
    """
    let conversation = try decoder.decode(Conversation.self, from: Data(json.utf8))
    #expect(conversation.tags.isEmpty)
    #expect(conversation.archiveCursor == 0)
}

// MARK: - GlobalSearch

@Test("search finds conversations by title, summary, tag and transcript; ranks by recency")
func searchAcrossSources() async throws {
    let store = try makeDigestWork(.memory)
    var now = Date.now
    let budget = try await store.commit(ConversationMutations.create(title: "帮我整理预算", now: now))
    _ = try await store.commit(ConversationMutations.append(conversationID: budget.id, messages: [
        msg(budget.id, .user, "帮我整理预算"),
        msg(budget.id, .assistant, "Q1 预算大约 200 万，先出方案。"),
    ], now: now))
    _ = try await store.commit(ConversationMutations.archive(conversationID: budget.id, summary: "整理 Q1 预算", tags: ["预算", "Q1"], through: 2))

    now = now.addingTimeInterval(60)
    let contract = try await store.commit(ConversationMutations.create(title: "合同问题", now: now))
    _ = try await store.commit(ConversationMutations.append(conversationID: contract.id, messages: [
        msg(contract.id, .user, "合同里的付款周期是多久？"),
        msg(contract.id, .assistant, "30 天。"),
    ], now: now))
    _ = try await store.commit(ConversationMutations.archive(conversationID: contract.id, summary: "确认合同付款周期", tags: ["合同"], through: 2))

    now = now.addingTimeInterval(60)
    let doc = ImportedDocument(
        id: "doc1", conversationID: contract.id, displayName: "预算说明.pdf", relativePath: "Imports/doc1.pdf",
        textDigest: "x", byteCount: 1, importedAt: now, autoSummary: "说明明年预算的分配\n先看第三节"
    )
    _ = try await store.commit(ConversationMutations.attachDocument(doc))

    let memories = MemoryStore()
    await memories.apply(.inserted(Memory(layer: .preference, key: "预算", content: "做预算时先给结论", source: .userEdit, sourceRef: "x")))
    await memories.apply(.inserted(Memory(layer: .profile, key: "x", content: "预算密码不要搜索到", source: .userEdit, sourceRef: "x", sensitivity: .private, allowsModelSend: false)))

    let state = try await store.read { $0 }
    let search = GlobalSearch()

    let budgetHits = search.search("预算", in: state, memories: await memories.all())
    #expect(budgetHits.map(\.kind) == [.document, .memory, .memory, .conversation],
            "newest first: document, memories (now), then the older budget chat; search is local so the private memory is the user's own to see")
    let budgetConversation = budgetHits.first { $0.id == budget.id }
    #expect(budgetConversation?.tags == ["预算", "Q1"])
    #expect(budgetConversation?.snippet?.contains("Q1 预算大约 200 万") == true, "snippet comes from the transcript, not the summary")

    let contractHits = search.search("付款周期", in: state, memories: [])
    #expect(contractHits.map(\.id) == [contract.id])
    #expect(contractHits.first?.snippet?.hasPrefix("…") == false, "match at the start of the message has no leading ellipsis")

    // Multi-term AND.
    #expect(search.search("合同 30", in: state, memories: []).map(\.id) == [contract.id])
    #expect(search.search("合同 999", in: state, memories: []).isEmpty)

    // Case-insensitive Latin.
    #expect(search.search("q1", in: state, memories: []).contains { $0.id == budget.id })

    // Blank query → nothing.
    #expect(search.search("   ", in: state, memories: []).isEmpty)

    // Nothing matches.
    #expect(search.search("不存在的词", in: state, memories: []).isEmpty)
}

@Test("search matches artifacts through their owning conversation")
func searchFindsArtifacts() async throws {
    let store = try makeDigestWork(.memory)
    let c = try await store.commit(ConversationMutations.create(title: "周报", now: Date.now))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [msg(c.id, .user, "写周报")], now: Date.now))
    let task = Task(id: "t1", title: "周报", updatedAt: Date.now, conversationID: c.id)
    let artifact = Artifact(id: "a1", taskID: "t1", executionID: "", relativePath: "Artifacts/weekly-report.md", contentDigest: "x", format: "md", version: 1, byteCount: 1)
    _ = try await store.commit(WorkMutation(type: "test.seed") { state in
        state.tasks["t1"] = task
        state.artifacts["a1"] = artifact
    })
    let state = try await store.read { $0 }
    let hits = GlobalSearch().search("周报", in: state, memories: [])
    #expect(hits.contains { $0.kind == .artifact && $0.conversationID == c.id && $0.title == "weekly-report.md" })
}

@Test("AppModel.search reads the store and memories without touching the network")
@MainActor
func appModelSearch() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = AppModel(work: try makeDigestWork(.memory), container: AppContainer(root: root))
    await model.bootstrapConversations()
    let id = try #require(model.activeConversationID)
    await model.persist([
        ConversationMessage(conversationID: id, seq: 0, role: .user, content: "记住张总下周来"),
        ConversationMessage(conversationID: id, seq: 0, role: .assistant, content: "好的。"),
    ])
    let hits = await model.search("张总")
    #expect(hits.count == 1)
    #expect(hits.first?.kind == .conversation)
    #expect(hits.first?.conversationID == id)
    #expect(await model.search("").isEmpty)
}

@Test("GlobalSearch finds todos and skills across memory and AppModel")
@MainActor
func searchFindsTodosAndSkills() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = AppModel(work: try makeDigestWork(.memory), container: AppContainer(root: root))
    await model.bootstrapConversations()

    _ = await model.addTodo(Todo(title: "核对回款明细", notes: "联系财务导出 12 月账单", source: .manual))
    _ = try model.saveSkill(
        name: "finance-audit",
        description: "回款与发票核对流程",
        content: "按客户逐笔核对回款明细。"
    )

    let hits = await model.search("回款")
    #expect(hits.contains { $0.kind == .todo && $0.title == "核对回款明细" })
    #expect(hits.contains { $0.kind == .skill && $0.title == "finance-audit" })
}
