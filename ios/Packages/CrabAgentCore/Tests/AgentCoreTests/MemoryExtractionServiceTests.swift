import Foundation
import Testing

@testable import AgentCore
import ContextLayer
import ProviderKit
import WorkStore

private func msg(_ conv: String, _ seq: UInt64, _ role: ConversationMessage.Role, _ text: String) -> ConversationMessage {
    ConversationMessage(conversationID: conv, seq: seq, role: role, content: text)
}

/// Thread-safe scripted transport (the struct copy above never records).
private final class RecordingText: TextCompletionTransport, @unchecked Sendable {
    private let box = RequestBox()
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

private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [TextCompletionRequest] = []
    func record(_ r: TextCompletionRequest) { lock.lock(); seen.append(r); lock.unlock() }
    var all: [TextCompletionRequest] { lock.lock(); defer { lock.unlock() }; return seen }
}

@Test("rule candidates land in the store; cursor advances; a second run mines nothing", arguments: [StoreKind.memory, StoreKind.sqlite])
func rulePass(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    let c = try await store.commit(ConversationMutations.create(title: "c", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "你好"),
        msg(c.id, 0, .assistant, "你好！"),
        msg(c.id, 0, .user, "请记住我对花生过敏"),
        msg(c.id, 0, .user, "我是做前端的"),
    ], now: Date()))

    let service = MemoryExtractionService(store: store, memories: memories)
    let report = await service.run(conversationID: c.id)
    #expect(report.minedMessages == 4)
    #expect(report.ruleCandidates == 2)
    #expect(report.inserted == 1, "explicit instruction is written directly")
    #expect(report.conflictPending == 1, "self-statement waits in the inbox")
    #expect(report.modelError == nil)

    let all = await memories.all()
    let explicit = all.first { $0.content == "我对花生过敏" }
    #expect(explicit?.confidence == .asserted, "explicit instruction is asserted")
    #expect(explicit?.sourceRef == "\(c.id)#3")
    let inferred = all.first { $0.content.hasPrefix("我是做前端的") }
    #expect(inferred?.confidence == .pending, "self-statement waits for the inbox")
    #expect(inferred?.layer == .profile)

    // Cursor advanced; nothing new → nothing mined, nothing written.
    #expect(try await store.read { $0.conversations[c.id]?.memoryExtractionCursor } == 4)
    let again = await service.run(conversationID: c.id)
    #expect(again.minedMessages == 0)
    #expect(again.inserted == 0)
}

@Test("model layer sees only the new transcript (no memory store) and its items become pending", arguments: [StoreKind.memory, StoreKind.sqlite])
func modelPass(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    // Pre-existing memory must never be sent to the model.
    await memories.apply(.inserted(Memory(layer: .profile, key: "秘密", content: "银行卡密码 123456", source: .userEdit, sourceRef: "x")))

    let c = try await store.commit(ConversationMutations.create(title: "c", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "<personal-context version=\"1\">\n\(ContextRenderer.preamble)\n[画像|已确认|x] 是前端负责人\n</personal-context>\n\n帮我看看下周的安排"),
        msg(c.id, 0, .assistant, "下周三有体检。"),
        msg(c.id, 0, .tool, "{\"ok\":true}"),
    ], now: Date()))

    let transport = RecordingText("""
    ```json
    [{"layer":"state","key":"体检","content":"下周三要体检","confidence":"pending"}]
    ```
    """)
    let service = MemoryExtractionService(store: store, memories: memories, transport: transport)
    let report = await service.run(conversationID: c.id)

    #expect(report.modelCandidates == 1)
    let sent = transport.requests.first?.userPrompt ?? ""
    #expect(sent.contains("下周三有体检"), "model sees the new transcript")
    #expect(!sent.contains("银行卡密码"), "model never sees the memory store")
    #expect(!sent.contains("personal-context"), "the injected block is stripped before sending")
    #expect(!sent.contains("{\"ok\":true}"), "tool traffic is not sent")

    let all = await memories.all()
    let mined = all.first { $0.content == "下周三要体检" }
    #expect(mined?.confidence == .pending)
    #expect(mined?.layer == .state)
}

@Test("a failing model call never blocks the rule layer or the cursor", arguments: [StoreKind.memory, StoreKind.sqlite])
func modelFailureIsSilent(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    let c = try await store.commit(ConversationMutations.create(title: "c", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "以后记住我喜欢喝美式"),
    ], now: Date()))
    let transport = RecordingText("", error: ProviderError(category: .rateLimit, status: 429))
    let report = await MemoryExtractionService(store: store, memories: memories, transport: transport).run(conversationID: c.id)

    #expect(report.modelError != nil)
    #expect(report.inserted == 1, "rule layer still lands")
    #expect(try await store.read { $0.conversations[c.id]?.memoryExtractionCursor } == 1, "cursor advances anyway")
    #expect(await memories.all().count == 1)
}

@Test("sensitive content from the model is rejected unless the user explicitly asked", arguments: [StoreKind.memory, StoreKind.sqlite])
func sensitiveGate(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    let c = try await store.commit(ConversationMutations.create(title: "c", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "我的银行卡密码是 888888"),
        msg(c.id, 0, .user, "请记住我的银行卡密码是 888888"),
    ], now: Date()))
    let transport = RecordingText(#"[{"layer":"profile","key":"密码","content":"银行卡密码是 888888"}]"#)
    let report = await MemoryExtractionService(store: store, memories: memories, transport: transport).run(conversationID: c.id)

    // Model item → pending → sensitive → rejected. Rule self-statement
    // "我的银行卡密码…" is not a self-statement prefix, so not mined.
    // The explicit instruction is user-requested sensitive → stored.
    #expect(report.rejected >= 1)
    #expect(report.inserted == 1)
    #expect(await memories.all().allSatisfy { $0.content.contains("888888") && $0.confidence == .asserted })
}

@Test("runAll skips conversations without new messages and handles several independently", arguments: [StoreKind.memory, StoreKind.sqlite])
func runAllSkipsFresh(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    let a = try await store.commit(ConversationMutations.create(title: "a", now: Date()))
    let b = try await store.commit(ConversationMutations.create(title: "b", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: a.id, messages: [msg(a.id, 0, .user, "记住我养了一只猫")], now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: b.id, messages: [msg(b.id, 0, .assistant, "你好")], now: Date()))

    let service = MemoryExtractionService(store: store, memories: memories)
    let reports = await service.runAll()
    #expect(reports.keys.count == 2)
    #expect(reports[a.id]?.inserted == 1)
    #expect(reports[b.id]?.inserted == 0, "assistant-only turn has no user facts")
    #expect(await memories.all().count == 1)
}

@Test("an exact repeat does not duplicate; a contradicting asserted fact goes to the inbox", arguments: [StoreKind.memory, StoreKind.sqlite])
func repeatDoesNotDuplicate(_ kind: StoreKind) async throws {
    let store = try makeWork(kind)
    let memories = MemoryStore()
    let c = try await store.commit(ConversationMutations.create(title: "c", now: Date()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "记住我住在杭州"), msg(c.id, 0, .user, "记住我住在杭州"),
    ], now: Date()))
    let first = await MemoryExtractionService(store: store, memories: memories).run(conversationID: c.id)
    #expect(first.inserted == 1, "the second identical write is a no-op")
    #expect(await memories.all().filter { !$0.archived }.count == 1)

    // Same key, new value, both asserted from conversation → the writer
    // does not silently replace what the user said; the new one goes to
    // the inbox and the user settles it (design §4.2 rule 4).
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [
        msg(c.id, 0, .user, "记住我住在上海"),
    ], now: Date()))
    let second = await MemoryExtractionService(store: store, memories: memories).run(conversationID: c.id)
    #expect(second.conflictPending == 1)
    let all = await memories.all()
    #expect(all.first { $0.content == "我住在杭州" }?.confidence == .asserted, "the old fact stays until the user decides")
    #expect(all.first { $0.content == "我住在上海" }?.confidence == .pending)
}
