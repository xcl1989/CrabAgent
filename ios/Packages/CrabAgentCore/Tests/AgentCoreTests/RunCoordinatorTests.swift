import Foundation
import Testing

@testable import AgentCore
import ProviderKit
import WorkStore

/// Scripts are keyed by turn index (1-based) so a multi-turn loop can be
/// simulated: turn 1 emits a tool call, turn 2 emits the final text.
private final class ScriptedTransport: RunCoordinatorTransport, @unchecked Sendable {
    let turns: [Int: [ProviderEvent]]
    private let lock = NSLock()
    private var seen = 0
    init(turns: [Int: [ProviderEvent]]) { self.turns = turns }
    func stream(request: RunCoordinatorTurnRequest) -> AsyncThrowingStream<ProviderEvent, any Error> {
        lock.lock(); seen += 1; let index = seen; lock.unlock()
        let script = turns[index] ?? []
        return AsyncThrowingStream { continuation in
            for event in script { continuation.yield(event) }
            continuation.finish()
        }
    }
}

/// Sendable step collector for `@Sendable` callbacks.
private final class StepCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [RunCoordinator.Step] = []
    func append(_ s: RunCoordinator.Step) { lock.lock(); items.append(s); lock.unlock() }
    var all: [RunCoordinator.Step] { lock.lock(); defer { lock.unlock() }; return items }
}

private func startStore(runID: String = "r1") async throws -> InMemoryWorkStore {
    let store = InMemoryWorkStore()
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: runID, now: Date(), provider: nil))
    return store
}

private func call(_ id: String, _ name: String, _ args: String) -> ProviderEvent {
    .toolCallDelta(ToolCallFragment(index: 0, id: id, name: name, argumentsDelta: args))
}

private func docTools(source: InMemoryDocumentSource = InMemoryDocumentSource(["doc1": "发票金额 1200 元，日期 2026-11-30。"])) -> ToolRegistry {
    let doc = ImportedDocument(id: "doc1", conversationID: "c1", displayName: "发票.pdf", relativePath: "Imports/doc1.pdf", textDigest: "d", byteCount: 100, importedAt: Date())
    return ToolRegistry.documentTools(conversationID: "c1", documents: [doc], source: source)
}

@Test("a cut stream with tool-call fragments never yields executable calls")
func cutStreamNoCalls() async throws {
    let store = try await startStore()
    let transport = ScriptedTransport(turns: [1: [call("call_a", "read_document", "{\"document_id\":\"doc1\"}")]])
    let collector = StepCollector()
    let outcome = await RunCoordinator(store: store, transport: transport, tools: docTools()).run(runID: "r1", history: [.user("hi")], systemPrompt: "") { collector.append($0) }
    guard case .interrupted = outcome else { Issue.record("expected interrupted, got \(outcome)"); return }
    let prepared = try await store.read { $0.invocations.count }
    #expect(prepared == 0)
    #expect(!collector.all.contains { if case .toolStarted = $0 { return true }; return false })
}

@Test("model → tool → model: the tool runs once, the receipt is fed back, final text returns")
func fullLoop() async throws {
    let store = try await startStore()
    let transport = ScriptedTransport(turns: [
        1: [call("call_a", "read_document", "{\"document_id\":\"doc1\"}"), .turnFinished(finishReason: "tool_calls")],
        2: [.textDelta("这张发票是 1200 元。"), .turnFinished(finishReason: "stop")],
    ])
    let collector = StepCollector()
    let outcome = await RunCoordinator(store: store, transport: transport, tools: docTools())
        .run(runID: "r1", history: [.user("发票多少钱")], systemPrompt: "你是助手") { collector.append($0) }
    let steps = collector.all
    guard case .completed(let text) = outcome else { Issue.record("expected completed, got \(outcome)"); return }
    #expect(text == "这张发票是 1200 元。")
    #expect(steps.contains(.toolStarted(executionID: "r1/turn1/call_a", name: "read_document")))
    #expect(steps.contains(.toolFinished(executionID: "r1/turn1/call_a", ok: true)))
    let invocation = try await store.read { $0.invocations["r1/turn1/call_a"] }
    #expect(invocation?.status == .succeeded)
    #expect(invocation?.receiptJSON?.contains("1200") == true)
}

@Test("a receipt already committed is replayed, not re-executed")
func replayNotReexecute() async throws {
    let store = try await startStore()
    // Pre-commit a succeeded invocation for the same execution ID.
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "call_a", name: "read_document", argumentsJSON: "{\"document_id\":\"doc1\"}"),
    ]))
    let digest = try Digest.digestArguments(jsonString: "{\"document_id\":\"doc1\"}")
    _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/call_a", expectedDigest: digest, resourceBinding: nil, now: Date()))
    _ = try await store.commit(InvocationMutations.commit(executionID: "r1/turn1/call_a", receipt: ToolReceipt(ok: true, output: "CACHED"), artifacts: [], checks: [], now: Date()))

    let transport = ScriptedTransport(turns: [
        1: [call("call_a", "read_document", "{\"document_id\":\"doc1\"}"), .turnFinished(finishReason: "tool_calls")],
        2: [.textDelta("done"), .turnFinished(finishReason: "stop")],
    ])
    let collector = StepCollector()
    _ = await RunCoordinator(store: store, transport: transport, tools: docTools())
        .run(runID: "r1", history: [.user("hi")], systemPrompt: "") { collector.append($0) }
    let started = collector.all.filter { if case .toolStarted = $0 { return true }; return false }.count
    #expect(started == 0, "replay must not emit toolStarted")
}

@Test("unknown tool or invalid arguments never reach a handler")
func schemaGate() async throws {
    let store = try await startStore()
    let transport = ScriptedTransport(turns: [1: [call("call_x", "bash", "{\"cmd\":\"rm -rf /\"}"), .turnFinished(finishReason: "tool_calls")]])
    let outcome = await RunCoordinator(store: store, transport: transport, tools: docTools()).run(runID: "r1", history: [.user("hi")], systemPrompt: "")
    guard case .interrupted(let reason) = outcome else { Issue.record("expected interrupted"); return }
    #expect(reason.contains("schema"))
    let prepared = try await store.read { $0.invocations.count }
    #expect(prepared == 0)
}

@Test("provider error surfaces as failed and persists nothing")
func providerErrorFails() async throws {
    let store = try await startStore()
    let transport = ScriptedTransport(turns: [1: [.turnError(ProviderError(category: .rateLimit, status: 429, retryAfter: 5))]])
    let outcome = await RunCoordinator(store: store, transport: transport).run(runID: "r1", history: [.user("hi")], systemPrompt: "")
    guard case .failed(let error) = outcome else { Issue.record("expected failed"); return }
    #expect(error.category == .rateLimit)
    #expect(error.isAutoRetryable)
}

@Test("document tools are scoped to the conversation and never leak paths")
func toolScoping() async {
    let registry = docTools()
    let listed = await registry.execute(name: "list_documents", argumentsJSON: "{}")
    #expect(listed.ok)
    #expect(listed.output.contains("发票.pdf"))
    #expect(!listed.output.contains("Imports/"), "relative path must not be visible to the model")
    let other = await registry.execute(name: "read_document", argumentsJSON: "{\"document_id\":\"someone-elses\"}")
    #expect(!other.ok)
    let extra = await registry.execute(name: "read_document", argumentsJSON: "{\"document_id\":\"doc1\",\"path\":\"/etc/passwd\"}")
    #expect(!extra.ok)
    let search = await registry.execute(name: "search_document", argumentsJSON: "{\"document_id\":\"doc1\",\"query\":\"1200\"}")
    #expect(search.ok && search.output.contains("1200"))
    let truncated = await registry.execute(name: "read_document", argumentsJSON: "{\"document_id\":\"doc1\",\"limit\":5}")
    #expect(truncated.ok && truncated.output.contains("已截断"))
}
