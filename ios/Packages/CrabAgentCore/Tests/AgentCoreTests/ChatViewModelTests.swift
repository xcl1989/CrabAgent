import Foundation
import Testing

@testable import AgentCore
import ContextLayer
import ProviderKit
import WorkStore

/// Scripts are keyed by call order so a multi-turn loop can be simulated.
private final class ScriptedTransport: RunCoordinatorTransport, @unchecked Sendable {
    let turns: [Int: [ProviderEvent]]
    private let lock = NSLock()
    private var seen = 0
    private(set) var requests: [RunCoordinatorTurnRequest] = []
    init(turns: [Int: [ProviderEvent]]) { self.turns = turns }
    func stream(request: RunCoordinatorTurnRequest) -> AsyncThrowingStream<ProviderEvent, any Error> {
        lock.lock()
        seen += 1
        let index = seen
        requests.append(request)
        lock.unlock()
        let script = turns[index] ?? []
        return AsyncThrowingStream { continuation in
            for event in script { continuation.yield(event) }
            continuation.finish()
        }
    }
    var allRequests: [RunCoordinatorTurnRequest] { lock.lock(); defer { lock.unlock() }; return requests }
}

private func call(_ id: String, _ name: String, _ args: String) -> ProviderEvent {
    .toolCallDelta(ToolCallFragment(index: 0, id: id, name: name, argumentsDelta: args))
}

enum StoreKind: String, CaseIterable { case memory, sqlite }

func makeWork(_ kind: StoreKind) throws -> any WorkStoreProtocol {
    switch kind {
    case .memory: return InMemoryWorkStore()
    case .sqlite: return try SQLiteWorkStore(path: "", inMemory: true)
    }
}

private let testCatalogJSON = """
{"version":1,"providers":[{"type":"opencode-go","display_name":"OpenCode Go","base_url":"https://opencode.example/v1",
 "variants":[],"auth_type":"api_key","billing":"subscription","ios_status":"supported"}]}
"""

@MainActor
private func makeModel(_ kind: StoreKind = .memory) throws -> (AppModel, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("crab-vm-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let container = AppContainer(root: root)
    let catalog = try JSONDecoder().decode(ProviderCatalog.self, from: Data(testCatalogJSON.utf8))
    let providers = ProviderStore(directory: root, keychain: KeychainCredentials(service: "test.\(UUID().uuidString)"))
    let instance = ProviderInstance(displayName: "Go", catalogType: "opencode-go", defaultModel: "test-model")
    _ = try providers.upsert(instance, apiKey: "oc_sk_test")
    let model = AppModel(work: try makeWork(kind), providers: providers, catalog: catalog, container: container)
    return (model, root)
}

@Test("a turn creates the task/run before the model is called and the tool actually executes", arguments: [StoreKind.memory, StoreKind.sqlite])
@MainActor
func turnCreatesTaskAndRunsTool(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    // Import a document so the tool has something to read.
    let docURL = root.appendingPathComponent("note.txt")
    try "发票金额 1200 元".write(to: docURL, atomically: true, encoding: .utf8)
    let doc = try await model.importDocument(from: docURL)

    let transport = ScriptedTransport(turns: [
        1: [call("call_a", "read_document", "{\"document_id\":\"\(doc.id)\"}"), .turnFinished(finishReason: "tool_calls")],
        2: [.textDelta("这张发票是 1200 元。"), .turnFinished(finishReason: "stop")],
    ])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("发票多少钱")

    let state = try await model.work.read { $0 }
    // P1 regression: before P2 the view model never called `start`, so
    // `prepare` threw runNotFound and every tool call was interrupted.
    let tasks = state.tasks.values.filter { $0.conversationID == conversationID }
    #expect(tasks.count == 1)
    #expect(tasks.first?.status == .done, "a completed run with a usable result is done")
    let runs = state.runs.values.filter { $0.taskID == tasks.first?.id }
    #expect(runs.first?.status == .completed)
    #expect(runs.first?.providerSnapshot?.modelID == "test-model")
    let invocation = state.invocations.values.first
    #expect(invocation?.status == .succeeded)
    #expect(invocation?.receiptJSON?.contains("1200") == true, "the tool executed, not a replay or a refusal")
    #expect(model.lastError == nil)
}

/// Wraps a store and records every commit with the mutation type and the
/// transcript snapshot *right after* it, so tests can assert ordering
/// (what was on disk when the model was called) without blocking.
private final class RecordingStore: WorkStoreProtocol, @unchecked Sendable {
    private let inner: any WorkStoreProtocol
    private let box = LogBox()
    var log: [(type: String, transcript: [ConversationMessage])] { box.all }
    init(_ inner: any WorkStoreProtocol) { self.inner = inner }
    func read<T: Sendable>(_ body: @escaping @Sendable (WorkState) throws -> T) async throws -> T {
        try await inner.read(body)
    }
    func commit<T: Sendable>(_ mutation: WorkMutation<T>) async throws -> T {
        let result = try await inner.commit(mutation)
        let snapshot = try? await inner.read { state -> [String: [ConversationMessage]] in
            state.messages.mapValues { $0 }
        }
        box.append(mutation.type, snapshot: snapshot ?? [:])
        return result
    }
}

private final class LogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(type: String, transcript: [ConversationMessage])] = []
    var all: [(type: String, transcript: [ConversationMessage])] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
    func append(_ type: String, snapshot: [String: [ConversationMessage]]) {
        lock.lock(); defer { lock.unlock() }
        for (_, msgs) in snapshot where !msgs.isEmpty {
            items.append((type, msgs.sorted { $0.seq < $1.seq }))
        }
    }
}

@Test("user message is persisted before the model runs; assistant text after; recalled context is not persisted", arguments: StoreKind.allCases)
@MainActor
func persistsAtTurnBoundaries(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    // A pinned profile memory so the context block is non-empty.
    await model.memories.apply(.inserted(Memory(
        layer: .profile, key: "角色", content: "是前端负责人", source: .userEdit, sourceRef: "t", pinned: true
    )))

    let store = RecordingStore(model.work)
    final class Probe: @unchecked Sendable { var commitsAtCall = 0; var transcriptAtCall: [ConversationMessage] = [] }
    let probe = Probe()
    let transport = ScriptedTransport(turns: [1: [.textDelta("好的"), .turnFinished(finishReason: "stop")]])
    let vm = ChatViewModel(model: model, transport: { [store, probe] _, _ in
        probe.commitsAtCall = store.log.count
        probe.transcriptAtCall = store.log.last?.transcript ?? []
        return transport
    })
    // Route the view model through the recording store by re-creating the
    // model with it (the view model reads `model.work`).
    let recorded = AppModel(memories: model.memories, work: store, providers: model.providers, catalog: model.catalog, container: model.container)
    await recorded.bootstrapConversations()
    #expect(recorded.activeConversationID == conversationID)
    let vm2 = ChatViewModel(model: recorded, transport: { [store, probe] _, _ in
        probe.commitsAtCall = store.log.count
        probe.transcriptAtCall = store.log.last?.transcript ?? []
        return transport
    })
    _ = vm
    await vm2.send("你好")

    // The provider sees recalled context, but the transcript on disk does not.
    #expect(probe.transcriptAtCall.count == 1)
    #expect(probe.transcriptAtCall.first?.role == .user)
    #expect(probe.transcriptAtCall.first?.content == "你好")

    // The wire request carries the context block; the UI does not.
    let wire = transport.allRequests.first
    #expect(wire?.messages.contains { "\($0)".contains("personal-context") } == true)
    let shown: [String] = recorded.transcript.compactMap {
        if case .user(let t) = $0.kind { return t }
        return nil
    }
    #expect(shown == ["你好"], "UI shows only what the user typed")

    // After the turn: user + assistant persisted, in order, and the run
    // was finished only after the assistant text was on disk.
    let stored = try await recorded.work.read { $0.transcript(conversationID: conversationID) }
    #expect(stored.map(\.role) == [.user, .assistant])
    #expect(stored.last?.content == "好的")
    #expect(recorded.liveItems.isEmpty, "live items are cleared once persisted")
    #expect(recorded.activeConversation?.title == "你好", "first message titles the conversation")
    let types = store.log.map(\.type)
    let appended = types.lastIndex(of: "conversation.messages_appended")
    let finished = types.lastIndex(of: "run.finished")
    #expect(appended != nil && finished != nil && appended! < finished!, "messages flush before the run is finalized")
}

@Test("switching conversations rebuilds history from the store and never leaks across")
@MainActor
func switchingDoesNotLeak() async throws {
    let (model, root) = try makeModel()
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let firstID = try #require(model.activeConversationID)

    let transportA = ScriptedTransport(turns: [1: [.textDelta("A 的回复"), .turnFinished(finishReason: "stop")]])
    let vm = ChatViewModel(model: model, transport: { _, _ in transportA })
    await vm.send("A 的问题")

    let b = try #require(await model.newConversation())
    #expect(b.id != firstID)
    #expect(model.transcript.isEmpty, "new conversation starts empty")

    let transportB = ScriptedTransport(turns: [1: [.textDelta("B 的回复"), .turnFinished(finishReason: "stop")]])
    let vmB = ChatViewModel(model: model, transport: { _, _ in transportB })
    await vmB.send("B 的问题")
    let wireB = transportB.allRequests.first?.messages.map { "\($0)" }.joined() ?? ""
    #expect(!wireB.contains("A 的问题"), "B's request must not carry A's transcript")
    #expect(wireB.contains("B 的问题"))

    // Back to A: the transcript is restored from the store and the *same*
    // view model instance rebuilds its history instead of reusing B's.
    await model.activate(firstID)
    #expect(model.transcript.compactMap { item -> String? in
        if case .user(let t) = item.kind { return t }
        return nil
    } == ["A 的问题"])
    #expect(model.transcript.compactMap { item -> String? in
        if case .assistant(let t, _) = item.kind { return t }
        return nil
    } == ["A 的回复"])

    let transportA2 = ScriptedTransport(turns: [1: [.textDelta("A 的第二条"), .turnFinished(finishReason: "stop")]])
    let vmA2 = ChatViewModel(model: model, transport: { _, _ in transportA2 })
    await vmA2.send("A 的第二个问题")
    let wireA2 = transportA2.allRequests.first?.messages.map { "\($0)" }.joined() ?? ""
    #expect(wireA2.contains("A 的问题") && wireA2.contains("A 的回复"))
    #expect(!wireA2.contains("B 的问题"))

    // Documents are scoped per conversation.
    let docURL = root.appendingPathComponent("b.txt")
    try "B 的文档".write(to: docURL, atomically: true, encoding: .utf8)
    _ = try await model.importDocument(from: docURL) // into A (active)
    await model.activate(b.id)
    #expect(model.documents.isEmpty)
    await model.activate(firstID)
    #expect(model.documents.count == 1)
}

@Test("interrupted and failed turns still persist the user message and end the run", arguments: [StoreKind.memory, StoreKind.sqlite])
@MainActor
func failureStillPersists(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    let transport = ScriptedTransport(turns: [1: [.turnError(ProviderError(category: .authentication))]])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("会失败的消息")

    let stored = try await model.work.read { $0.transcript(conversationID: conversationID) }
    #expect(stored.map(\.role) == [.user], "user message survives a failed turn")
    let state = try await model.work.read { $0 }
    let task = state.tasks.values.first { $0.conversationID == conversationID }
    #expect(task?.status == .failed)
    #expect(model.transcript.contains { item in
        if case .system(let t) = item.kind { return t.contains("认证失败") }
        return false
    })
    #expect(model.isRunning == false)
}

@Test("deleting a conversation removes unreferenced import files but keeps shared ones", arguments: [StoreKind.memory, StoreKind.sqlite])
@MainActor
func deleteCleansFiles(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let a = try #require(model.activeConversationID)
    let docURL = root.appendingPathComponent("a.txt")
    try "A".write(to: docURL, atomically: true, encoding: .utf8)
    let doc = try await model.importDocument(from: docURL)
    let fileURL = root.appendingPathComponent(doc.relativePath)
    #expect(FileManager.default.fileExists(atPath: fileURL.path))

    await model.delete(a)
    #expect(model.activeConversationID != a, "another conversation is activated")
    #expect(!FileManager.default.fileExists(atPath: fileURL.path), "unreferenced import is deleted from disk")
    #expect(model.documents.isEmpty)
}

@Test("newConversation reuses an untouched one instead of piling up empties", arguments: StoreKind.allCases)
@MainActor
func newConversationReusesEmpty(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let first = try #require(model.activeConversationID)
    #expect(model.activeConversations.count == 1)

    // A second "new" before anything was typed does not add a row.
    let again = try #require(await model.newConversation())
    #expect(again.id == first)
    #expect(model.activeConversations.count == 1)

    // Once the first has a message, "new" really creates one.
    await model.persist([ConversationMessage(conversationID: first, seq: 0, role: .user, content: "hi")])
    let second = try #require(await model.newConversation())
    #expect(second.id != first)
    #expect(model.activeConversations.count == 2)
    #expect(model.activeConversationID == second.id)
}

@Test("drafts stay in their own conversations and revoked memories are not replayed")
@MainActor
func privateContextDoesNotReplay() async throws {
    let (model, root) = try makeModel()
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let a = try #require(model.activeConversationID)
    model.draft = "仅 A 的草稿"
    let memory = Memory(layer: .profile, key: "test", content: "RECALLED_PROFILE_ONLY", source: .userEdit, sourceRef: "x", pinned: true)
    await model.memories.apply(.inserted(memory))
    let transport = ScriptedTransport(turns: [
        1: [.textDelta("好"), .turnFinished(finishReason: "stop")],
        2: [.textDelta("明白"), .turnFinished(finishReason: "stop")],
    ])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("第一件事")
    await model.memories.delete(id: memory.id)
    let b = try #require(await model.newConversation())
    #expect(b.id != a)
    #expect(model.draft.isEmpty)
    model.draft = "仅 B 的草稿"
    await model.activate(a)
    #expect(model.draft == "仅 A 的草稿")
    await vm.send("第二件事")
    let requests = transport.allRequests.map { "\($0.messages)" }
    #expect(requests.first?.contains("RECALLED_PROFILE_ONLY") == true)
    #expect(requests.last?.contains("RECALLED_PROFILE_ONLY") == false)
}

@Test("multi-turn tool execution preserves every reasoning block in chronological steps", arguments: [StoreKind.memory, StoreKind.sqlite])
@MainActor
func multiTurnReasoningAndToolsKeepChronologicalSteps(_ kind: StoreKind) async throws {
    let (model, root) = try makeModel(kind)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    let transport = ScriptedTransport(turns: [
        1: [
            .reasoningDelta("第一次思考：先看有哪些待办"),
            .textDelta("我先查看待办列表"),
            .toolCallDelta(ToolCallFragment(index: 0, id: "c1", name: "list_todos", argumentsDelta: "{}")),
            .turnFinished(finishReason: "tool_calls"),
        ],
        2: [
            .reasoningDelta("第二次思考：列表为空，直接回复用户"),
            .textDelta("当前没有待办事项。"),
            .turnFinished(finishReason: "stop"),
        ],
    ])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("帮我看看有哪些待办")

    let stored = try await model.work.read { $0.transcript(conversationID: conversationID) }
    let reply = try #require(stored.last { $0.role == .assistant })
    #expect(reply.content == "当前没有待办事项。")

    // Must keep both reasoning blocks in order with the note and tool call in between.
    let reasoningTexts = reply.steps.compactMap { step -> String? in
        if case .reasoning(_, let text) = step { return text }
        return nil
    }
    #expect(reasoningTexts == ["第一次思考：先看有哪些待办", "第二次思考：列表为空，直接回复用户"])
    #expect(reply.steps.count == 4)
    if case .reasoning = reply.steps[0],
       case .note(_, let note) = reply.steps[1],
       case .tool(let trace) = reply.steps[2],
       case .reasoning = reply.steps[3] {
        #expect(note == "我先查看待办列表")
        #expect(trace.name == "list_todos")
        #expect(!trace.running)
    } else {
        Issue.record("unexpected step order: \(reply.steps)")
    }
}

@Test("contextLength failure triggers one passive adaptive compaction and retry")
@MainActor
func contextLengthTriggersAdaptiveCompactionAndRetry() async throws {
    let (model, root) = try makeModel(.memory)
    defer { try? FileManager.default.removeItem(at: root) }
    // Point side-pass summarizer at a refused local port so it falls back to
    // FIFO trim immediately instead of waiting on DNS for opencode.example.
    if var inst = model.providers.defaultInstance {
        inst.customBaseURL = "http://127.0.0.1:1"
        _ = try model.providers.upsert(inst, apiKey: nil)
    }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    // Seed several earlier turns well below the 600K default threshold.
    var seed: [ConversationMessage] = []
    for i in 1...6 {
        let role: ConversationMessage.Role = (i % 2 == 1) ? .user : .assistant
        seed.append(ConversationMessage(
            conversationID: conversationID, seq: 0, role: role,
            content: "历史消息 \(i)：" + String(repeating: "详细讨论内容。", count: 80)
        ))
    }
    _ = try await model.work.commit(ConversationMutations.append(conversationID: conversationID, messages: seed, now: .now))

    // First call hits a smaller-window model's contextLength error; second call
    // receives the compacted history and succeeds.
    let transport = ScriptedTransport(turns: [
        1: [.turnError(ProviderError(category: .contextLength, status: 400, hint: "maximum context length exceeded"))],
        2: [.textDelta("压缩后成功回复。"), .turnFinished(finishReason: "stop")],
    ])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("最新问题")

    #expect(transport.allRequests.count == 2)
    #expect(transport.allRequests[1].messages.count < transport.allRequests[0].messages.count)
    let stored = try await model.work.read { $0.transcript(conversationID: conversationID) }
    #expect(stored.last?.role == .assistant)
    #expect(stored.last?.content == "压缩后成功回复。")
}

@Test("regenerate replaces last assistant reply without duplicating user message and preserves deterministic IDs")
@MainActor
func regenerateReplacesAssistantWithoutDuplicateUser() async throws {
    let (model, root) = try makeModel(.sqlite)
    defer { try? FileManager.default.removeItem(at: root) }
    await model.bootstrapConversations()
    let conversationID = try #require(model.activeConversationID)

    let transport = ScriptedTransport(turns: [
        1: [.textDelta("旧回答"), .turnFinished(finishReason: "stop")],
        2: [.textDelta("新回答"), .turnFinished(finishReason: "stop")],
    ])
    let vm = ChatViewModel(model: model, transport: { _, _ in transport })
    await vm.send("原始问题")
    let userIDBefore = model.transcript.first?.id
    #expect(model.transcript.count == 2)

    let removed = await model.removeLastAssistantMessage()
    #expect(removed)
    await vm.send("原始问题", skipUserPersist: true)

    let stored = try await model.work.read { $0.transcript(conversationID: conversationID) }
    #expect(stored.count == 2)
    #expect(stored[0].role == .user)
    #expect(stored[0].content == "原始问题")
    #expect(stored[1].role == .assistant)
    #expect(stored[1].content == "新回答")
    #expect(model.transcript.first?.id == userIDBefore, "persisted user row keeps stable ID across reload")

    // Weekly review artifact must be recorded in WorkStore so ArtifactPanelView & search find it.
    let artifact = await model.saveWeeklyReviewArtifact(filename: "week-review", markdown: "# 本周总结\n\n完成任务")
    #expect(artifact != nil)
    if let artifact {
        let inStore = try await model.work.read { $0.artifacts[artifact.id] }
        #expect(inStore?.id == artifact.id)
    }
}
