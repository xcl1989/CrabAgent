import Foundation
import GRDB
import Testing

@testable import WorkStore

private func fixedDate(_ seconds: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + seconds)
}

private func user(_ text: String) -> ConversationMessage {
    ConversationMessage(conversationID: "c", seq: 0, role: .user, content: text, createdAt: fixedDate())
}

private func assistant(_ text: String, calls: [String] = []) -> ConversationMessage {
    ConversationMessage(conversationID: "c", seq: 0, role: .assistant, content: text, toolCallIDs: calls, createdAt: fixedDate())
}

@Test("messages get strictly increasing seq and the conversation orders by last activity", arguments: StoreKind.allCases)
func appendAssignsSeq(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let c1 = try await store.commit(ConversationMutations.create(title: "  发票整理  ", now: fixedDate()))
    #expect(c1.title == "发票整理", "title is trimmed")
    _ = try await store.commit(ConversationMutations.create(title: "", now: fixedDate(1))) // defaults to 新对话

    let first = try await store.commit(ConversationMutations.append(conversationID: c1.id, messages: [user("你好")], now: fixedDate(2)))
    #expect(first.map(\.seq) == [1])
    let second = try await store.commit(ConversationMutations.append(conversationID: c1.id, messages: [assistant("你好！"), user("再见")], now: fixedDate(10)))
    #expect(second.map(\.seq) == [2, 3])

    let order = try await store.read { $0.conversationsSorted().map(\.id) }
    #expect(order.first == c1.id, "most recently active first")
    let transcript = try await store.read { $0.transcript(conversationID: c1.id) }
    #expect(transcript.map(\.content) == ["你好", "你好！", "再见"])
    #expect(transcript.map(\.conversationID) == Array(repeating: c1.id, count: 3), "store overrides the caller's conversation id")
}

@Test("appending to an archived conversation revives it; rename ignores blank", arguments: StoreKind.allCases)
func archiveAndRename(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let c = try await store.commit(ConversationMutations.create(title: "旧对话", now: fixedDate()))
    _ = try await store.commit(ConversationMutations.setArchived(conversationID: c.id, archived: true))
    #expect(try await store.read { $0.conversationsSorted().isEmpty })
    #expect(try await store.read { $0.conversationsSorted(includeArchived: true).count == 1 })

    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [user("继续")], now: fixedDate(5)))
    #expect(try await store.read { $0.conversations[c.id]?.archived } == false)

    let renamed = try await store.commit(ConversationMutations.rename(conversationID: c.id, title: "   "))
    #expect(renamed.title == "旧对话", "blank rename keeps the old title")
    let long = try await store.commit(ConversationMutations.rename(conversationID: c.id, title: String(repeating: "长", count: 60)))
    #expect(long.title.count == ConversationMutations.titleMaxLength)
}

private func record(_ id: String, _ conv: String, at seconds: TimeInterval = 0) -> ImportedDocument {
    ImportedDocument(id: id, conversationID: conv, displayName: "\(id).pdf", relativePath: "Imports/\(id).pdf",
                     textDigest: "d", byteCount: 10, importedAt: fixedDate(seconds))
}

@Test("documents bind to a conversation, are shared by reference, and are deleted only when unreferenced", arguments: StoreKind.allCases)
func documentBinding(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let a = try await store.commit(ConversationMutations.create(title: "A", now: fixedDate()))
    let b = try await store.commit(ConversationMutations.create(title: "B", now: fixedDate()))
    _ = try await store.commit(ConversationMutations.attachDocument(record("doc1", a.id, at: 2)))
    _ = try await store.commit(ConversationMutations.attachDocument(record("doc2", a.id, at: 1)))
    _ = try await store.commit(ConversationMutations.attachDocument(record("doc1", a.id, at: 2))) // idempotent
    #expect(try await store.read { $0.conversations[a.id]?.documentIDs } == ["doc1", "doc2"])
    #expect(try await store.read { $0.documents(conversationID: a.id).map(\.id) } == ["doc2", "doc1"], "import order, not binding order")
    #expect(try await store.read { $0.documents(conversationID: b.id).isEmpty })

    // Detaching doc2 removes its record (only A referenced it) and hands
    // the caller the path to delete.
    let stillPath = try await store.commit(ConversationMutations.detachDocument(conversationID: a.id, documentID: "doc2"))
    #expect(stillPath == "Imports/doc2.pdf", "doc2 was only referenced by A → record removed, path returned")
    #expect(try await store.read { $0.importedDocuments["doc2"] } == nil)
}

@Test("delete removes transcript and unreferenced documents; refuses while a task in it is running", arguments: StoreKind.allCases)
func deleteRules(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let c = try await store.commit(ConversationMutations.create(title: "带任务", now: fixedDate()))
    _ = try await store.commit(ConversationMutations.attachDocument(record("doc1", c.id)))
    _ = try await store.commit(ConversationMutations.attachDocument(record("doc2", c.id, at: 1)))
    #expect(try await store.read { $0.conversations[c.id]?.documentIDs } == ["doc1", "doc2"])

    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil, conversationID: c.id))
    await #expect(throws: WorkStoreError.activeRunExists("r1")) {
        _ = try await store.commit(ConversationMutations.delete(conversationID: c.id, now: fixedDate()))
    }

    _ = try await store.commit(TaskMutations.finishRun(runID: "r1", status: .completed, resultSummary: "", now: fixedDate(1)))
    let orphaned = try await store.commit(ConversationMutations.delete(conversationID: c.id, now: fixedDate(2)))
    #expect(Set(orphaned) == ["Imports/doc1.pdf", "Imports/doc2.pdf"])
    #expect(try await store.read { $0.conversations[c.id] } == nil)
    #expect(try await store.read { $0.messages[c.id] } == nil)
    #expect(try await store.read { $0.importedDocuments.isEmpty })
    #expect(try await store.read { $0.tasks["t1"] != nil }, "tasks are history, not deleted with the conversation")
}

@Test("a document still referenced by another conversation survives deletion of one of them", arguments: StoreKind.allCases)
func sharedDocumentSurvives(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let a = try await store.commit(ConversationMutations.create(title: "A", now: fixedDate()))
    let b = try await store.commit(ConversationMutations.create(title: "B", now: fixedDate()))
    let doc = record("doc1", a.id)
    _ = try await store.commit(ConversationMutations.attachDocument(doc))
    // Bind the same id to B too (e.g. a duplicated conversation).
    let docB = ImportedDocument(id: "doc1", conversationID: b.id, displayName: doc.displayName, relativePath: doc.relativePath, textDigest: "d", byteCount: 10, importedAt: doc.importedAt)
    _ = try await store.commit(ConversationMutations.attachDocument(docB))
    #expect(try await store.read { $0.conversations[b.id]?.documentIDs } == ["doc1"])

    let orphaned = try await store.commit(ConversationMutations.delete(conversationID: a.id, now: fixedDate()))
    #expect(orphaned.isEmpty, "doc1 is still referenced by B")
    #expect(try await store.read { $0.importedDocuments["doc1"] != nil })

    let gone = try await store.commit(ConversationMutations.delete(conversationID: b.id, now: fixedDate()))
    #expect(gone == [doc.relativePath])
    #expect(try await store.read { $0.importedDocuments["doc1"] } == nil)
}

@Test("extraction cursor only moves forward and transcript(afterSeq:) returns the unmined tail", arguments: StoreKind.allCases)
func extractionCursor(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let c = try await store.commit(ConversationMutations.create(title: "c", now: fixedDate()))
    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [user("a"), assistant("b")], now: fixedDate()))
    _ = try await store.commit(ConversationMutations.advanceExtractionCursor(conversationID: c.id, to: 2))
    _ = try await store.commit(ConversationMutations.advanceExtractionCursor(conversationID: c.id, to: 1))
    #expect(try await store.read { $0.conversations[c.id]?.memoryExtractionCursor } == 2)

    _ = try await store.commit(ConversationMutations.append(conversationID: c.id, messages: [user("c")], now: fixedDate()))
    let tail = try await store.read { $0.transcript(conversationID: c.id, afterSeq: 2) }
    #expect(tail.map(\.content) == ["c"])
}

@Test("a database written before conversations exist still decodes", arguments: StoreKind.allCases)
func decodesLegacyState(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let legacyJSON = """
    {"tasks":{},"runs":{},"invocations":{},"requests":{},"artifacts":{},"checks":{},
     "artifactVersions":{},"eventSeq":3,"consumedApprovals":[],"resumedFrom":{}}
    """
    let decoder = JSONDecoder()
    let state = try decoder.decode(WorkState.self, from: Data(legacyJSON.utf8))
    #expect(state.eventSeq == 3)
    #expect(state.conversations.isEmpty)
    #expect(state.messages.isEmpty)
    #expect(state.messageSeq.isEmpty)
    _ = store
}

@Test("a P1 work.sqlite (no conversation keys) upgrades in place and keeps its tasks")
func upgradesP1DatabaseOnDisk() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crab-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("work.sqlite").path

    // Build the row with the real encoder, then strip the P2 keys the way a
    // P1 build would never have written them. Every other field therefore
    // comes from the actual encoders, not from a hand-typed JSON sample.
    let legacy = try SQLiteWorkStore(path: path)
    _ = try await legacy.commit(TaskMutations.start(taskID: "t1", title: "旧任务", runID: "r1", now: fixedDate(), provider: nil))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let state = try await legacy.read { $0 }
    var dict = try JSONSerialization.jsonObject(with: encoder.encode(state)) as! [String: Any]
    dict.removeValue(forKey: "conversations")
    dict.removeValue(forKey: "messages")
    dict.removeValue(forKey: "messageSeq")
    // P1 tasks had no conversationID key either.
    var tasks = dict["tasks"] as! [String: [String: Any]]
    tasks["t1"]?.removeValue(forKey: "conversationID")
    dict["tasks"] = tasks
    let legacyPayload = try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])
    let queue = try DatabaseQueue(path: path)
    try await queue.write { db in
        try db.execute(sql: "INSERT OR REPLACE INTO work_state (id, payload, event_seq, updated_at) VALUES (1, ?, 2, ?)", arguments: [legacyPayload, Date()])
    }

    // Open with current code: the legacy payload must decode.
    let upgraded = try SQLiteWorkStore(path: path)
    let task = try await upgraded.read { $0.tasks["t1"] }
    #expect(task?.title == "旧任务")
    #expect(task?.conversationID == nil)

    // New writes round-trip and survive another reopen.
    let c = try await upgraded.commit(ConversationMutations.create(title: "升级后的对话", now: fixedDate()))
    _ = try await upgraded.commit(ConversationMutations.append(conversationID: c.id, messages: [user("hello")], now: fixedDate()))
    let again = try SQLiteWorkStore(path: path)
    #expect(try await again.read { $0.transcript(conversationID: c.id).map(\.content) } == ["hello"])
    #expect(try await again.read { $0.tasks["t1"]?.title } == "旧任务")
}

@Test("a follow-up persists in SQLite and archive clears it")
func followUpPersists() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("crab-follow-\(UUID()).sqlite")
    defer {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
    let first = try SQLiteWorkStore(path: url.path)
    let conversation = try await first.commit(ConversationMutations.create(title: "Follow up", now: .now))
    _ = try await first.commit(ConversationMutations.setFollowUp(conversationID: conversation.id, marked: true))
    let reopened = try SQLiteWorkStore(path: url.path)
    #expect(try await reopened.read { $0.conversations[conversation.id]?.followUp } == true)
    _ = try await reopened.commit(ConversationMutations.setArchived(conversationID: conversation.id, archived: true))
    #expect(try await reopened.read { $0.conversations[conversation.id]?.followUp } == false)
}

@Test("a conversation row without followUp decodes (P2 database)")
func conversationWithoutFollowUpDecodes() throws {
    let legacy = #"{"id":"conv-legacy","title":"旧对话","lastMessageSeq":0,"lastActiveAt":0,"archived":false,"documentIDs":[],"memoryExtractionCursor":0,"createdAt":0}"#
    let decoded = try JSONDecoder().decode(Conversation.self, from: Data(legacy.utf8))
    #expect(decoded.id == "conv-legacy")
    #expect(decoded.followUp == nil)
    #expect(decoded.followUp != true)
}

@Test("transcriptPage slices newest page first and paginates backward by beforeSeq")
func transcriptPagePagination() async throws {
    let store = InMemoryWorkStore()
    let conv = try await store.commit(ConversationMutations.create(title: "分页测试", now: fixedDate()))
    let msgs = (1...5).map { i in
        ConversationMessage(conversationID: conv.id, seq: 0, role: i % 2 == 1 ? .user : .assistant, content: "m\(i)", createdAt: fixedDate())
    }
    _ = try await store.commit(ConversationMutations.append(conversationID: conv.id, messages: msgs, now: fixedDate()))

    let page1 = try await store.read { $0.transcriptPage(conversationID: conv.id, limit: 2) }
    #expect(page1.messages.map(\.content) == ["m4", "m5"])
    #expect(page1.hasMore == true)

    let page2 = try await store.read { $0.transcriptPage(conversationID: conv.id, beforeSeq: page1.messages.first?.seq, limit: 2) }
    #expect(page2.messages.map(\.content) == ["m2", "m3"])
    #expect(page2.hasMore == true)

    let page3 = try await store.read { $0.transcriptPage(conversationID: conv.id, beforeSeq: page2.messages.first?.seq, limit: 2) }
    #expect(page3.messages.map(\.content) == ["m1"])
    #expect(page3.hasMore == false)
}
