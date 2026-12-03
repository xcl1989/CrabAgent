import Foundation
import Testing

@testable import WorkStore

private func fixedDate(_ seconds: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + seconds)
}

private let args = "{\"document_id\":\"doc1\",\"page\":1}"
private func argsDigest() throws -> String { try Digest.digestArguments(jsonString: args) }

@Test("committed receipt is replayed, never re-executed", arguments: StoreKind.allCases)
func receiptReplay(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: args),
    ]))
    _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: try argsDigest(), resourceBinding: nil, now: fixedDate(1)))
    _ = try await store.commit(InvocationMutations.commit(
        executionID: "r1/turn1/c1", receipt: ToolReceipt(ok: true, output: "page text"),
        artifacts: [], checks: [], now: fixedDate(2)
    ))
    let second = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: try argsDigest(), resourceBinding: nil, now: fixedDate(3)))
    guard case .replay(let json) = second else { Issue.record("expected replay, got \(second)"); return }
    #expect(json.contains("page text"))
}

@Test("resumed run deduplicates against the same execution ID from its lineage", arguments: StoreKind.allCases)
func resumeDeduplicates(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: args),
    ]))
    _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: try argsDigest(), resourceBinding: nil, now: fixedDate(1)))
    _ = try await store.commit(InvocationMutations.commit(executionID: "r1/turn1/c1", receipt: ToolReceipt(ok: true, output: "x"), artifacts: [], checks: [], now: fixedDate(2)))
    _ = try await store.commit(TaskMutations.interrupt(runID: "r1", reason: "crash", now: fixedDate(3)))
    _ = try await store.commit(TaskMutations.resume(taskID: "t1", newRunID: "r2", now: fixedDate(4), provider: nil))
    let prepared = try await store.commit(InvocationMutations.prepare(runID: "r2", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: args),
    ]))
    #expect(prepared.count == 1)
    #expect(prepared.first?.status == .succeeded, "same lineage+turn+call resolves to the committed receipt")
}

@Test("approval is bound to the exact digest and can only be consumed once", arguments: StoreKind.allCases)
func approvalBinding(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let digest = try argsDigest()
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(TaskMutations.requestUser(TaskRequest(
        id: "q1", taskID: "t1", runID: "r1", kind: .approval, actionDigest: digest,
        summary: "发送 doc1", expiresAt: fixedDate(100)
    ), now: fixedDate(1)))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: args),
    ], approvalID: "q1"))

    // Undecided → rejected, approval stays unconsumed.
    do {
        _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: digest, resourceBinding: nil, now: fixedDate(2)))
        Issue.record("expected requestRejected")
    } catch let error as WorkStoreError { #expect(error == .requestRejected) }
    _ = try await store.commit(TaskMutations.decide(requestID: "q1", approve: true, now: fixedDate(3)))

    // Approved but wrong arguments → digest mismatch, approval still unconsumed.
    do {
        _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: "tampered", resourceBinding: nil, now: fixedDate(4)))
        Issue.record("expected digestMismatch")
    } catch let error as WorkStoreError { #expect(error == .digestMismatch) }
    let first = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: digest, resourceBinding: nil, now: fixedDate(5)))
    guard case .claimed = first else { Issue.record("expected claim"); return }
    _ = try await store.commit(InvocationMutations.commit(executionID: "r1/turn1/c1", receipt: ToolReceipt(ok: true, output: "x"), artifacts: [], checks: [], now: fixedDate(6)))

    // A different invocation reusing the consumed approval must be refused.
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn2", calls: [
        PreparedCall(callID: "c2", name: "read_document", argumentsJSON: args),
    ], approvalID: "q1"))
    await #expect(throws: WorkStoreError.requestAlreadyDecided("q1")) {
        _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn2/c2", expectedDigest: digest, resourceBinding: nil, now: fixedDate(7)))
    }
}

@Test("expired or rejected approval never executes", arguments: StoreKind.allCases)
func expiredOrRejectedApproval(_ kind: StoreKind) async throws {
    let store = try makeStore(kind)
    let digest = try argsDigest()
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: fixedDate(), provider: nil))
    _ = try await store.commit(TaskMutations.requestUser(TaskRequest(
        id: "q1", taskID: "t1", runID: "r1", kind: .approval, actionDigest: digest,
        summary: "s", expiresAt: fixedDate(10)
    ), now: fixedDate(1)))
    _ = try await store.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: args),
    ], approvalID: "q1"))
    _ = try await store.commit(TaskMutations.decide(requestID: "q1", approve: true, now: fixedDate(2)))
    await #expect(throws: WorkStoreError.requestExpired("q1")) {
        _ = try await store.commit(InvocationMutations.claim(executionID: "r1/turn1/c1", expectedDigest: digest, resourceBinding: nil, now: fixedDate(20)))
    }
    let stillPrepared = try await store.read { $0.invocations["r1/turn1/c1"]?.status }
    #expect(stillPrepared == .prepared)
}

@Test("action digest is canonical: key order does not matter")
func canonicalDigest() throws {
    let a = try Digest.digestArguments(jsonString: "{\"b\":1,\"a\":{\"y\":2,\"x\":3}}")
    let b = try Digest.digestArguments(jsonString: "{\"a\":{\"x\":3,\"y\":2},\"b\":1}")
    #expect(a == b)
    let c = try Digest.digestArguments(jsonString: "{\"a\":1,\"b\":2}")
    #expect(a != c)
}
