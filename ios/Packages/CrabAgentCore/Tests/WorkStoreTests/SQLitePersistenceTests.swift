import Foundation
import Testing

@testable import WorkStore

@Test("state survives closing and reopening the database file")
func persistsAcrossReopen() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crab-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("work.sqlite").path

    let first = try SQLiteWorkStore(path: path)
    _ = try await first.commit(TaskMutations.start(taskID: "t1", title: "提取发票", runID: "r1", now: Date(), provider: nil))
    _ = try await first.commit(InvocationMutations.prepare(runID: "r1", turnID: "turn1", calls: [
        PreparedCall(callID: "c1", name: "read_document", argumentsJSON: "{}"),
    ]))

    // Reopen from disk: a new instance must see the committed state.
    let second = try SQLiteWorkStore(path: path)
    let task = try await second.read { $0.tasks["t1"] }
    let invocation = try await second.read { $0.invocations["r1/turn1/c1"] }
    #expect(task?.status == .inProgress)
    #expect(invocation?.status == .prepared)

    // Event sequence continues rather than restarting at 1.
    let seqBefore = try await second.read { $0.eventSeq }
    _ = try await second.commit(TaskMutations.cancel(taskID: "t1", now: Date()))
    let seqAfter = try await second.read { $0.eventSeq }
    #expect(seqAfter == seqBefore + 1)
}

@Test("a mutation that throws leaves the persisted state untouched")
func failedMutationIsAtomic() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crab-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try SQLiteWorkStore(path: dir.appendingPathComponent("work.sqlite").path)
    _ = try await store.commit(TaskMutations.start(taskID: "t1", title: "a", runID: "r1", now: Date(), provider: nil))
    let seqBefore = try await store.read { $0.eventSeq }
    await #expect(throws: WorkStoreError.taskNotFound("nope")) {
        _ = try await store.commit(TaskMutations.cancel(taskID: "nope", now: Date()))
    }
    let seqAfter = try await store.read { $0.eventSeq }
    #expect(seqAfter == seqBefore, "a failed mutation must not advance the sequence")
}
