import Foundation
import Testing

@testable import AgentCore
import ProviderKit
@testable import WorkStore

private func makeTodoWork(_ kind: StoreKind) throws -> any WorkStoreProtocol {
    switch kind {
    case .memory: return InMemoryWorkStore()
    case .sqlite: return try SQLiteWorkStore(path: "", inMemory: true)
    }
}

private struct NoModel: Error {}

private final class ScriptedText: TextCompletionTransport, @unchecked Sendable {
    private let box = VoiceRequestBox()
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

private final class VoiceRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [TextCompletionRequest] = []
    func record(_ r: TextCompletionRequest) { lock.lock(); seen.append(r); lock.unlock() }
    var all: [TextCompletionRequest] { lock.lock(); defer { lock.unlock() }; return seen }
}

// MARK: - Todo store

@Test("todo lifecycle: create, patch, complete, reopen, delete — both stores", arguments: [StoreKind.memory, StoreKind.sqlite])
func todoLifecycle(_ kind: StoreKind) async throws {
    let store = try makeTodoWork(kind)
    let created = try await store.commit(TodoMutations.create(Todo(title: "  给张总回电话  ", dueAt: .now.addingTimeInterval(3600), priority: .high, source: .voice)))
    #expect(created.title == "给张总回电话")
    #expect(created.isOpen)

    let patched = try await store.commit(TodoMutations.update(id: created.id, notes: "关于付款条款", clearDue: true))
    #expect(patched.notes == "关于付款条款")
    #expect(patched.dueAt == nil, "clearDue removes the date")

    let done = try await store.commit(TodoMutations.complete(id: created.id, done: true, now: .now))
    #expect(done.done && done.completedAt != nil)
    let again = try await store.commit(TodoMutations.complete(id: created.id, done: true, now: .now.addingTimeInterval(10)))
    // SQLite stores ISO 8601 timestamps at whole-second precision, so the
    // second read is the first one truncated — anything under a second
    // apart is the same instant.
    if let a = again.completedAt, let b = done.completedAt {
        #expect(Swift.abs(a.timeIntervalSince(b)) < 1, "completing twice keeps the first timestamp (\(a) vs \(b))")
    } else {
        Issue.record("completedAt should be set after completing")
    }
    let reopened = try await store.commit(TodoMutations.complete(id: created.id, done: false, now: .now))
    #expect(!reopened.done && reopened.completedAt == nil)

    _ = try await store.commit(TodoMutations.delete(id: created.id))
    #expect(try await store.read { (state: WorkState) in state.todos.isEmpty })
    await #expect(throws: WorkStoreError.invalidTransition("todo not found")) {
        try await store.commit(TodoMutations.complete(id: "missing", done: true, now: .now))
    }
}

@Test("empty titles are refused; ordering puts follow-ups first, then by due date")
func todoValidationAndOrder() async throws {
    let store = try makeTodoWork(.memory)
    await #expect(throws: WorkStoreError.invalidTransition("empty todo title")) {
        try await store.commit(TodoMutations.create(Todo(title: "   ")))
    }
    let conv = try await store.commit(ConversationMutations.create(title: "c", now: .now))
    let later = try await store.commit(TodoMutations.create(Todo(title: "B", dueAt: .now.addingTimeInterval(7200))))
    let sooner = try await store.commit(TodoMutations.create(Todo(title: "A", dueAt: .now.addingTimeInterval(3600))))
    let follow = try await store.commit(TodoMutations.create(Todo(title: "跟进", conversationID: conv.id, source: .followUp)))
    let noDate = try await store.commit(TodoMutations.create(Todo(title: "无日期")))
    let order = try await store.read { $0.openTodos().map(\.id) }
    #expect(order.first == follow.id, "follow-ups before everything")
    #expect(order.dropFirst().prefix(2).map { $0 } == [sooner.id, later.id], "then by due date ascending")
    #expect(order.last == noDate.id)
    #expect(try await store.read { $0.openTodos(conversationID: conv.id).map(\.id) } == [follow.id])
    #expect(try await store.read { $0.hasOpenFollowUp(conversationID: conv.id) })
}

@Test("deleting or archiving a conversation keeps its open todos but unlinks them", arguments: [StoreKind.memory, StoreKind.sqlite])
func todoUnlinkOnConversationChange(_ kind: StoreKind) async throws {
    let store = try makeTodoWork(kind)
    let conv = try await store.commit(ConversationMutations.create(title: "c", now: .now))
    let open = try await store.commit(TodoMutations.create(Todo(title: "未完成", conversationID: conv.id)))
    let done = try await store.commit(TodoMutations.create(Todo(title: "已完成", done: true, conversationID: conv.id)))

    _ = try await store.commit(ConversationMutations.setArchived(conversationID: conv.id, archived: true))
    #expect(try await store.read { $0.todos[open.id]?.conversationID } == nil, "archiving unlinks the open follow-up")
    #expect(try await store.read { $0.todos[done.id]?.conversationID } == conv.id, "a completed one keeps its link as history")
    #expect(try await store.read { $0.todos.count } == 2, "nothing is deleted")

    _ = try await store.commit(ConversationMutations.setArchived(conversationID: conv.id, archived: false))
    _ = try await store.commit(ConversationMutations.delete(conversationID: conv.id, now: .now))
    #expect(try await store.read { $0.todos[done.id]?.conversationID } == nil)
    #expect(try await store.read { $0.todos.count } == 2)
}

@Test("follow-up migration is idempotent and clears the legacy flag", arguments: [StoreKind.memory, StoreKind.sqlite])
func followUpMigration(_ kind: StoreKind) async throws {
    let store = try makeTodoWork(kind)
    let flagged = try await store.commit(ConversationMutations.create(title: "核对交付", now: .now))
    let plain = try await store.commit(ConversationMutations.create(title: "普通", now: .now))
    _ = try await store.commit(ConversationMutations.setFollowUp(conversationID: flagged.id, marked: true))

    let first = try await store.commit(TodoMutations.migrateFollowUps(now: .now))
    #expect(first == 1)
    let migrated = try await store.read { $0.openTodos(conversationID: flagged.id) }
    #expect(migrated.count == 1)
    #expect(migrated.first?.source == .followUp)
    #expect(migrated.first?.title == "核对交付")
    #expect(try await store.read { $0.conversations[flagged.id]?.followUp } == nil, "flag cleared")
    #expect(try await store.read { $0.conversations[plain.id]?.followUp } == nil)

    let second = try await store.commit(TodoMutations.migrateFollowUps(now: .now))
    #expect(second == 0, "nothing to migrate the second time")
    #expect(try await store.read { $0.todos.count } == 1)
}

@Test("a P2 database without the todos key still decodes")
func legacyWithoutTodos() throws {
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    let json = """
    {"tasks":{},"runs":{},"invocations":{},"requests":{},"artifacts":{},"checks":{},"artifactVersions":{},"eventSeq":0,"consumedApprovals":[],"resumedFrom":{}}
    """
    let state = try decoder.decode(WorkState.self, from: Data(json.utf8))
    #expect(state.todos.isEmpty)
}

// MARK: - VoiceNoteStructure parsing

@Test("voice structure parsing: todos with due/person, deduped people, dropped junk")
func voiceParsing() {
    let now = Date(timeIntervalSince1970: 1_765_000_000) // 2025-12-05T…Z
    let raw = """
    ```json
    {"todos":[{"title":"给张总回电话","due":"2026-12-08T17:00:00+08:00","person":"张总"},
              {"title":"出 Q1 方案","due":"2026-12-06T09:00:00+0800"},
              {"title":"","due":"2026-12-06T09:00:00+08:00"},
              {"title":"模糊时间的事","due":"下周"}],
     "people":["张总","张总","李经理",""],"questions":["法务付款周期是多少？"],"notes":"和张总聊了 Q1 预算"}
    ```
    """
    let out = VoiceNoteStructure.parse(raw, now: now)!
    #expect(out.todos.count == 3)
    #expect(out.todos[0].person == "张总")
    #expect(out.todos[0].due != nil)
    #expect(out.todos[1].due != nil, "+0800 without colon is accepted")
    #expect(out.todos[2].due == nil, "vague dates are not guessed")
    #expect(out.people == ["张总", "李经理"])
    #expect(out.questions == ["法务付款周期是多少？"])
    #expect(out.notes == "和张总聊了 Q1 预算")
}

@Test("voice parsing rejects garbage, past dates, and caps lists")
func voiceParsingEdges() {
    #expect(VoiceNoteStructure.parse("not json") == nil)
    #expect(VoiceNoteStructure.parse("[]") == nil)
    #expect(VoiceNoteStructure.parse("{\"todos\":[],\"people\":[],\"questions\":[],\"notes\":\"\"}") != nil)
    let past = Date(timeIntervalSince1970: 1_765_000_000)
    let out = VoiceNoteStructure.parse("{\"todos\":[{\"title\":\"昨天的事\",\"due\":\"2025-12-01T10:00:00+08:00\"}],\"people\":[],\"questions\":[],\"notes\":\"\"}", now: past)!
    #expect(out.todos.first?.due == nil, "a date before now is dropped")
    var many = ""
    for i in 0..<30 { many += (many.isEmpty ? "" : ",") + "{\"title\":\"t\(i)\"}" }
    let capped = VoiceNoteStructure.parse("{\"todos\":[\(many)],\"people\":[],\"questions\":[],\"notes\":\"\"}")!
    #expect(capped.todos.count == 12)
}

@Test("voice prompt carries the transcript, current time and timezone — nothing else")
func voicePrompt() {
    let now = Date(timeIntervalSince1970: 1_765_000_000)
    let prompt = VoiceNoteStructure.userPrompt(transcript: "刚才和张总聊了", now: now)
    #expect(prompt.contains("当前时间："))
    #expect(prompt.contains("用户时区："))
    #expect(prompt.contains("刚才和张总聊了"))
    let long = VoiceNoteStructure.userPrompt(transcript: String(repeating: "字", count: 9_000), now: now)
    #expect(long.hasSuffix("…[已截断]"))
}

// MARK: - VoiceNoteService

@Test("voice service: empty → .empty, no provider → .noProvider, failure → .failed, success → .structured")
func voiceServiceOutcomes() async {
    let transport = ScriptedText("{\"todos\":[{\"title\":\"给张总回电话\"}],\"people\":[\"张总\"],\"questions\":[],\"notes\":\"\"}")
    let service = VoiceNoteService(transport: transport)
    #expect(await service.structure(transcript: "   \n") == .empty)
    #expect(transport.requests.isEmpty, "empty transcript never calls the model")
    #expect(await VoiceNoteService(transport: nil).structure(transcript: "有内容") == .noProvider)

    let failing = VoiceNoteService(transport: ScriptedText("", error: NoModel()))
    if case .failed = await failing.structure(transcript: "有内容") {} else { Issue.record("expected .failed") }
    #expect(await VoiceNoteService(transport: ScriptedText("garbage")).structure(transcript: "有内容") == .failed("empty"))

    if case .structured(let out) = await service.structure(transcript: "刚才和张总聊了，记得回电话") {
        #expect(out.todos.map(\.title) == ["给张总回电话"])
        #expect(out.people == ["张总"])
    } else { Issue.record("expected .structured") }
    #expect(transport.requests.first?.userPrompt.contains("记得回电话") == true)
}
