import Foundation
import Testing
@testable import AgentCore

private final class StubMeetingMoltTransport: DesktopTransport, @unchecked Sendable {
    private let lock = NSLock()
    var recordedRequests: [URLRequest] = []
    var handler: (@Sendable (URLRequest) throws -> (Data, Int))?

    private func recordAndGetHandler(_ request: URLRequest) -> (@Sendable (URLRequest) throws -> (Data, Int))? {
        lock.lock()
        defer { lock.unlock() }
        recordedRequests.append(request)
        return handler
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard let fn = recordAndGetHandler(request) else { return (Data(), 500) }
        return try fn(request)
    }
}

@MainActor
@Suite("Desktop Meetings & Molt Rollback API")
struct DesktopMeetingsAndMoltTests {
    private func makePairedLink(transport: StubMeetingMoltTransport) -> DesktopLink {
        let store = InMemoryDesktopLinkStore()
        let cfg = DesktopLinkConfig(
            serverURL: URL(string: "http://100.64.0.1:5210")!,
            token: "test-jwt",
            deviceID: 1,
            deviceName: "iPhone",
            defaultWorkspace: "/tmp/ws"
        )
        _ = store.save(cfg)
        return DesktopLink(transport: transport, store: store)
    }

    @Test("syncPhoneMeeting creates, imports transcript, patches ended status, and analyzes")
    func syncPhoneMeetingRoundTrip() async throws {
        let transport = StubMeetingMoltTransport()
        transport.handler = { req in
            let path = req.url?.path ?? ""
            let method = req.httpMethod ?? "GET"
            if path == "/api/meetings" && method == "POST" {
                let json = """
                {"id":"m1","title":"周会","participants":["张三"],"template":"weekly","status":"active","note_count":0,"has_minutes":false,"duration_seconds":0,"started_at":"2026-12-31T10:00:00Z","updated_at":"2026-12-31T10:00:00Z","notes":[],"minutes":{}}
                """
                return (Data(json.utf8), 200)
            }
            if path == "/api/meetings/m1/import" && method == "POST" {
                let json = """
                {"imported_count":2,"meeting":{"id":"m1","title":"周会","participants":["张三"],"template":"weekly","status":"active","note_count":2,"has_minutes":false,"duration_seconds":0,"started_at":"2026-12-31T10:00:00Z","updated_at":"2026-12-31T10:00:00Z","notes":[],"minutes":{}}}
                """
                return (Data(json.utf8), 200)
            }
            if path == "/api/meetings/m1" && method == "PATCH" {
                let json = """
                {"id":"m1","title":"周会","participants":["张三"],"template":"weekly","status":"ended","note_count":2,"has_minutes":false,"duration_seconds":180,"started_at":"2026-12-31T10:00:00Z","updated_at":"2026-12-31T10:03:00Z","notes":[],"minutes":{}}
                """
                return (Data(json.utf8), 200)
            }
            if path == "/api/meetings/m1/analyze" && method == "POST" {
                let json = """
                {"minutes":{"summary":"完成接口对齐","decisions":["采用 v2 协议"],"action_items":[{"id":"a1","title":"更新文档","assignee":"张三","deadline":"2027-01-05","priority":"high","checked":true}],"open_questions":[],"highlights":[]},"meeting":{"id":"m1","title":"周会","participants":["张三"],"template":"weekly","status":"ended","note_count":2,"has_minutes":true,"duration_seconds":180,"started_at":"2026-12-31T10:00:00Z","updated_at":"2026-12-31T10:04:00Z","notes":[],"minutes":{"summary":"完成接口对齐","decisions":["采用 v2 协议"],"action_items":[{"id":"a1","title":"更新文档","assignee":"张三","deadline":"2027-01-05","priority":"high","checked":true}],"open_questions":[],"highlights":[]}}}
                """
                return (Data(json.utf8), 200)
            }
            return (Data(), 404)
        }

        let link = makePairedLink(transport: transport)
        let synced = try await link.syncPhoneMeeting(
            title: "周会",
            transcript: "张三说下周采用 v2 协议，记得更新文档。",
            participants: ["张三"],
            template: .weekly,
            durationSeconds: 180,
            analyze: true
        )
        #expect(synced.id == "m1")
        #expect(synced.hasMinutes == true)
        #expect(synced.minutes.decisions == ["采用 v2 协议"])
        #expect(synced.minutes.actionItems.count == 1)
        #expect(transport.recordedRequests.count == 4)
    }

    @Test("Session Molt list, diff, and rollback decode cleanly")
    func sessionMoltFlow() async throws {
        let transport = StubMeetingMoltTransport()
        transport.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/sessions/s1/molts" {
                let json = #"[{"molt_id":"molt_001","session_id":"s1","branch_id":"main","description":"编辑 config.py","method":"edit","file_count":1,"workspace":"/tmp/ws","created_at":"2026-12-31T10:00:00"}]"#
                return (Data(json.utf8), 200)
            }
            if path == "/api/sessions/s1/molts/molt_001/diff" {
                let json = #"{"molt_id":"molt_001","diffs":[{"file":"config.py","diff":"--- a\n+++ b\n-old\n+new"}]}"#
                return (Data(json.utf8), 200)
            }
            if path == "/api/sessions/s1/molts/molt_001/rollback" {
                let json = #"{"molt_id":"molt_001","restored":1,"files":["config.py"]}"#
                return (Data(json.utf8), 200)
            }
            return (Data(), 404)
        }

        let link = makePairedLink(transport: transport)
        let molts = try await link.fetchSessionMolts(sessionID: "s1")
        #expect(molts.count == 1)
        #expect(molts[0].displayTitle == "编辑 config.py")

        let diff = try await link.fetchMoltDiff(sessionID: "s1", moltID: "molt_001")
        #expect(diff.diffs.count == 1)
        #expect(diff.diffs[0].file == "config.py")

        let rb = try await link.rollbackMolt(sessionID: "s1", moltID: "molt_001")
        #expect(rb.restored == 1)
        #expect(rb.files == ["config.py"])
    }

    @Test("Run rollback decodes 409 conflict payload instead of failing opaquely")
    func runRollbackConflictDecoding() async throws {
        let transport = StubMeetingMoltTransport()
        transport.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/tasks/7/runs/12/changes" {
                let json = #"{"run_id":12,"task_id":7,"status":"completed","molt_count":1,"changes":[{"file":"app.py","molt_id":"m9","status":"modified","changed":true}]}"#
                return (Data(json.utf8), 200)
            }
            if path == "/api/tasks/7/runs/12/rollback" {
                let json = #"{"detail":{"status":"conflict","restored":[],"conflicts":[{"file":"app.py","reason":"存在更晚的恢复点"}],"skipped_unchanged":0,"forced":false}}"#
                return (Data(json.utf8), 409)
            }
            return (Data(), 404)
        }

        let link = makePairedLink(transport: transport)
        let changes = try await link.fetchRunChanges(taskID: 7, runID: 12)
        #expect(changes.changes.count == 1)
        #expect(changes.changes[0].changed == true)

        let conflict = try await link.rollbackRun(taskID: 7, runID: 12, force: false)
        #expect(conflict.status == "conflict")
        #expect(conflict.conflicts.count == 1)
        #expect(conflict.conflicts[0].file == "app.py")
    }
}
