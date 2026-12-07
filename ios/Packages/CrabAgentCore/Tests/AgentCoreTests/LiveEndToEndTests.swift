import Foundation
import Testing

@testable import AgentCore
import ProviderKit
import WorkStore

/// Live end-to-end against a real provider. Skipped unless
/// `CRAB_LIVE_PROVIDER_KEY` is set, so CI never needs credentials.
/// Run locally:
///   CRAB_LIVE_PROVIDER_KEY=... CRAB_LIVE_MODEL=deepseek-v4.1-flash xcrun swift test --filter live
private struct LiveConfig {
    static var key: String? { ProcessInfo.processInfo.environment["CRAB_LIVE_PROVIDER_KEY"] }
    static var baseURL: URL { URL(string: ProcessInfo.processInfo.environment["CRAB_LIVE_BASE_URL"] ?? "https://opencode.ai/zen/go/v1")! }
    static var model: String { ProcessInfo.processInfo.environment["CRAB_LIVE_MODEL"] ?? "deepseek-v4.1-flash" }
}

@Test(.enabled(if: LiveConfig.key != nil, "CRAB_LIVE_PROVIDER_KEY not set"))
func liveModelReadsImportedDocument() async throws {
    let key = LiveConfig.key!
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crab-live-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("invoice.txt")
    try "发票编号 INV-2026-0417，金额 1280.50 元，开票日期 2026-11-30，购买方：示例科技有限公司。".write(to: file, atomically: true, encoding: .utf8)

    let container = AppContainer(root: dir.appendingPathComponent("container"))
    let conversationID = "live-\(UUID().uuidString)"
    let doc = try await container.importDocument(from: file, conversationID: conversationID)
    #expect(doc.byteCount > 0)

    let store = try SQLiteWorkStore(path: dir.appendingPathComponent("work.sqlite").path)
    let runID = "live-run"
    _ = try await store.commit(TaskMutations.start(taskID: "live", title: "live", runID: runID, now: Date(), provider: nil))

    let transport = HTTPTransport(config: .init(
        baseURL: LiveConfig.baseURL, apiKey: key, model: LiveConfig.model,
        extraHeaders: HTTPTransport.extraHeaders(catalogType: "opencode-go", conversationID: conversationID)
    ))
    let tools = ToolRegistry.documentTools(conversationID: conversationID, documents: [doc], source: container)
    let coordinator = RunCoordinator(store: store, transport: transport, tools: tools)

    final class Log: @unchecked Sendable {
        var steps: [String] = []
        let lock = NSLock()
        func add(_ s: String) { lock.lock(); steps.append(s); lock.unlock() }
    }
    let log = Log()
    let outcome = await coordinator.run(
        runID: runID,
        history: [.user("我导入的发票金额是多少？只回答数字。")],
        systemPrompt: "你是助手。需要时调用工具读取文档。回答简短。"
    ) { step in
        switch step {
        case .toolStarted(_, let name): log.add("start:\(name)")
        case .toolFinished(_, let ok): log.add("finish:\(ok)")
        case .textDelta: break
        case .modelTurnStarted, .reasoningDelta, .toolTrace, .usage, .turnCompleted, .approvalRequested: break
        }
    }

    guard case .completed(let text) = outcome else {
        Issue.record("live run did not complete: \(outcome)")
        return
    }
    #expect(text.contains("1280"), "model should have read the amount from the tool; got: \(text)")
    #expect(log.steps.contains("start:read_document"), "model must have called read_document; steps=\(log.steps)")
    let invocation = try await store.read { $0.invocations.values.first }
    #expect(invocation?.status == .succeeded)
}
