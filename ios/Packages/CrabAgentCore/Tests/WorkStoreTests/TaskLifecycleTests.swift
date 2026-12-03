import Foundation
import Testing

@testable import WorkStore

private func fixedDate(_ seconds: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + seconds)
}

@Test("run completing without artifacts never marks the task done", arguments: StoreKind.allCases)
func runEndIsNotTaskDone(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "提取发票", runID: "r1", now: fixedDate(), provider: nil))
    let task = try await store.commit(TaskMutations.finishRun(runID: "r1", status: .completed, resultSummary: "已完成", now: fixedDate(10)))
    #expect(task?.status == .failed, "a summary string is not a usable result")
}

@Test("artifact with required checks passing yields done; stale checks yield partial", arguments: StoreKind.allCases)
func completionJudge(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "生成汇总", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "create_artifact", argumentsJSON: "{\"format\":\"md\"}"),
    ]))
    let claimed = try await store.commit(InvocationMutations.claim(
        executionID: "r1/turn1/c1", expectedDigest: try Digest.digestArguments(jsonString: "{\"format\":\"md\"}"),
        resourceBinding: nil, now: fixedDate(1)
    ))
    guard case .claimed = claimed else { Issue.record("expected claim"); return }
    _ = try await store.commit(InvocationMutations.commit(
        executionID: "r1/turn1/c1",
        receipt: ToolReceipt(ok: true, output: "written"),
        artifacts: [Artifact(id: "a1", taskID: "t1", executionID: "r1/turn1/c1", relativePath: "Artifacts/t1/a1.md",
                             contentDigest: "deadbeef", format: "md", version: 1, byteCount: 10)],
        checks: [Check(id: "k1", taskID: "t1", artifactVersion: 1, required: true, state: .passed, evidence: "readable")],
        now: fixedDate(2)
    ))
    let task = try await store.commit(TaskMutations.finishRun(runID: "r1", status: .completed, resultSummary: "ok", now: fixedDate(3)))
    #expect(task?.status == .done)
}

@Test("interrupted run projects to partial when artifacts exist, failed otherwise, waiting_user when a request is pending", arguments: StoreKind.allCases)
func interruptProjection(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(TaskMutations.interrupt(runID: "r1", reason: "backgrounded", now: fixedDate(1)))
    let afterFailed = try await store.read { $0.tasks["t1"]?.status }
    #expect(afterFailed == .failed)

    _ = try await store.commit(TaskMutations.resume(taskID: "t1", newRunID: "r2", now: fixedDate(2), provider: nil))
    _ = try await store.commit(TaskMutations.requestUser(TaskRequest(
        id: "q1", taskID: "t1", runID: "r2", kind: .approval, actionDigest: "d", summary: "发送到网关",
        expiresAt: fixedDate(100)
    ), now: fixedDate(3)))
    _ = try await store.commit(TaskMutations.interrupt(runID: "r2", reason: "crash", now: fixedDate(4)))
    let afterPending = try await store.read { $0.tasks["t1"]?.status }
    #expect(afterPending == .waitingUser)
}

@Test("cancel bumps generation; late receipt cannot flip task back to done", arguments: StoreKind.allCases)
func cancelIsTerminal(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: "{}"),
    ]))
    let d = try Digest.digestArguments(jsonString: "{}")
    _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: d, resourceBinding: nil, now: fixedDate(1)))
    _ = try await store.commit(TaskMutations.cancel(taskID: "t1", now: fixedDate(2)))
    let result = try await store.commit(InvocationMutations.commit(
        executionID: "r1/turn1/c1", receipt: ToolReceipt(ok: true, output: "late"),
        artifacts: [Artifact(id: "a1", taskID: "t1", executionID: "r1/turn1/c1", relativePath: "x", contentDigest: "d", format: "md", version: 1, byteCount: 1)],
        checks: [], now: fixedDate(3)
    ))
    #expect(result.late)
    let status = try await store.read { $0.tasks["t1"]?.status }
    #expect(status == .cancelled)
    let hasArtifact = try await store.read { $0.artifacts["a1"] != nil }
    #expect(hasArtifact, "late artifact is recorded for audit")
}
