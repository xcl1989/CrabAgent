import AgentCore
import Foundation
import ProviderKit
import Testing

@Suite("Phase 2 desktop commander tests")
struct Phase2UpgradeTests {
    @Test("DesktopEventParser decodes session, tool, confirm, and global task events")
    func parsesDesktopSSEEvents() {
        #expect(DesktopEventParser.parse(.init(event: "keepalive", data: "{}")) == .keepalive)
        #expect(
            DesktopEventParser.parse(.init(event: "message_created", data: #"{"connected":true,"running":true}"#))
                == .connected(running: true)
        )
        #expect(
            DesktopEventParser.parse(.init(event: "thinking_delta", data: #"{"content":"分析中"}"#))
                == .thinkingDelta("分析中")
        )
        #expect(
            DesktopEventParser.parse(.init(event: "text_delta", data: #"{"delta":"完成"}"#))
                == .textDelta("完成")
        )
        #expect(
            DesktopEventParser.parse(.init(event: "tool_call", data: #"{"id":"c1","name":"bash","summary":"ls -la"}"#))
                == .toolCall(id: "c1", name: "bash", summary: "ls -la")
        )
        #expect(
            DesktopEventParser.parse(.init(event: "tool_confirm_request", data: #"{"request_key":"rk1","title":"运行命令","description":"rm -rf","risk_level":"high"}"#))
                == .confirmRequest(key: "rk1", title: "运行命令", description: "rm -rf", riskLevel: "high")
        )
        #expect(
            DesktopEventParser.parse(.init(event: "task_updated", data: #"{"task_id":42,"status":"done","result_summary":"搞定"}"#))
                == .taskUpdated(taskID: 42, status: "done", summary: "搞定")
        )
    }

    @Test("DesktopEventStream builds session and global SSE URLs")
    func buildsSSEURLs() {
        let base = URL(string: "https://mac.ts.net")!
        let sessionURL = DesktopEventStream.streamURL(serverURL: base, token: "jwt", sessionID: "s-1")
        #expect(sessionURL?.path == "/api/events")
        #expect(sessionURL?.query?.contains("session_id=s-1") == true)
        #expect(sessionURL?.query?.contains("token=jwt") == true)

        let globalURL = DesktopEventStream.streamURL(serverURL: base, token: "jwt", sessionID: nil)
        #expect(globalURL?.path == "/api/events/global")
    }

    @Test("DesktopLink capabilities, handoff with workspace/agent, cancel, retry and webSearch")
    @MainActor
    func desktopLinkPhase2Endpoints() async throws {
        final class StubTransport: DesktopTransport, @unchecked Sendable {
            var lastHandoffBody: [String: Any]?
            func send(_ request: URLRequest) async throws -> (Data, Int) {
                let path = request.url?.path ?? ""
                if path == "/api/mobile/capabilities" {
                    let json = """
                    {"default_workspace":"/ws/a","recent_workspaces":["/ws/a","/ws/b"],
                     "agents":[{"name":"main","display_name":"默认","icon":"🦀","runtime":"llm","enabled":true,"availability":"ready"},
                               {"name":"antigravity","display_name":"Antigravity","icon":"🛰️","runtime":"acp","enabled":true,"availability":"ready"}],
                     "features":{"searxng":true,"officecli":true}}
                    """
                    return (Data(json.utf8), 200)
                }
                if path == "/api/handoff" {
                    if let body = request.httpBody {
                        lastHandoffBody = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
                    }
                    return (Data(#"{"task_id":10,"session_id":"s-10","status":"started"}"#.utf8), 200)
                }
                if path == "/api/tasks/10/cancel" {
                    return (Data(#"{"id":10,"title":"t","status":"cancelled"}"#.utf8), 200)
                }
                if path == "/api/tasks/10/retry" {
                    return (Data(#"{"task":{"id":10,"title":"t","status":"in_progress"},"run_id":2}"#.utf8), 200)
                }
                if path == "/api/mobile/web-search" {
                    return (Data(#"{"results":[{"title":"CrabAgent","url":"https://example.com","snippet":"AI"}]}"#.utf8), 200)
                }
                return (Data(), 404)
            }
        }

        let transport = StubTransport()
        let store = InMemoryDesktopLinkStore()
        _ = store.save(DesktopLinkConfig(
            serverURL: URL(string: "https://mac.ts.net")!,
            token: "tok", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/ws/a"
        ))
        let link = DesktopLink(transport: transport, store: store)

        let caps = try await link.fetchCapabilities()
        #expect(caps.recentWorkspaces == ["/ws/a", "/ws/b"])
        #expect(caps.agents.contains { $0.name == "antigravity" && $0.isReady })
        #expect(caps.features.searxng && caps.features.officecli)

        let handoff = try await link.handOff(message: "修 bug", workspace: "/ws/b", agentName: "antigravity")
        #expect(handoff.taskID == 10)
        #expect(transport.lastHandoffBody?["workspace"] as? String == "/ws/b")
        #expect(transport.lastHandoffBody?["agent_name"] as? String == "antigravity")

        let cancelled = try await link.cancelTask(id: 10)
        #expect(cancelled.status == "cancelled")
        let retried = try await link.retryTask(id: 10)
        #expect(retried.status == "in_progress")

        let hits = try await link.webSearch(query: "CrabAgent")
        #expect(hits.count == 1 && hits[0].title == "CrabAgent")
    }
}
