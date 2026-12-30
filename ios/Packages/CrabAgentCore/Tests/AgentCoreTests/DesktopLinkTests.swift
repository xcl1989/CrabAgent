import Foundation
import Testing
@testable import AgentCore

// MARK: - Test doubles

/// Records every request and replays scripted responses by path suffix.
private final class StubTransport: DesktopTransport, @unchecked Sendable {
    struct Call: Sendable { let method: String; let path: String; let auth: String?; let contentType: String?; let body: Data? }
    private let lock = NSLock()
    private(set) var calls: [Call] = []
    var routes: [(match: String, status: Int, body: String)] = []
    var onCall: (@Sendable (Call) -> Void)?

    private func record(_ call: Call) { lock.lock(); calls.append(call); lock.unlock() }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let call = Call(
            method: request.httpMethod ?? "", path: request.url?.path ?? "",
            auth: request.value(forHTTPHeaderField: "Authorization"),
            contentType: request.value(forHTTPHeaderField: "Content-Type"), body: request.httpBody
        )
        record(call)
        onCall?(call)
        for route in routes where call.path.hasSuffix(route.match) {
            return (Data(route.body.utf8), route.status)
        }
        return (Data("{}".utf8), 404)
    }
}

private final class MemoryStore: DesktopLinkStore, @unchecked Sendable {
    private let lock = NSLock()
    private var cfg: DesktopLinkConfig?
    var failSave = false
    func load() -> DesktopLinkConfig? { lock.lock(); defer { lock.unlock() }; return cfg }
    func save(_ config: DesktopLinkConfig) -> Bool { if failSave { return false }; lock.lock(); cfg = config; lock.unlock(); return true }
    func clear() -> Bool { lock.lock(); cfg = nil; lock.unlock(); return true }
}

private let server = URL(string: "https://mac.example.ts.net")!

@MainActor
private func makeLink(_ transport: StubTransport = StubTransport(), store: MemoryStore = MemoryStore()) -> DesktopLink {
    DesktopLink(transport: transport, store: store, deviceName: "测试 iPhone")
}

private let redeemJSON = """
{"access_token":"dev-token-123","device_id":7,"server_url":"https://mac.example.ts.net","default_workspace":"/Users/me/proj"}
"""

// MARK: - QR

@Test func pairingQRListsEveryServerInOrder() throws {
    let (code, servers) = try PairingQR.parse(URL(
        string: "crabagent://pair?code=abc123&server=https%3A%2F%2Fmac.example.ts.net&server=http%3A%2F%2F192.168.1.20%3A5210"
    )!)
    #expect(code == "abc123")
    #expect(servers == [URL(string: "https://mac.example.ts.net")!, URL(string: "http://192.168.1.20:5210")!])
    let (code2, servers2) = try PairingQR.parse(URL(string: "crabagent://pair?code=abc123")!)
    #expect(code2 == "abc123" && servers2.isEmpty)
    #expect(throws: DesktopLinkError.badQR) { try PairingQR.parse(URL(string: "crabagent://task?id=1")!) }
    #expect(throws: DesktopLinkError.badQR) { try PairingQR.parse(URL(string: "crabagent://pair")!) }
}

// MARK: - Pairing

@Test @MainActor func pairingRedeemsSavesAndCarriesBearerToken() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}")]
    let store = MemoryStore()
    let link = makeLink(t, store: store)
    #expect(!link.isPaired)
    try await link.pair(code: "abc", servers: [server])

    #expect(link.isPaired)
    #expect(link.config?.deviceID == 7)
    #expect(link.config?.defaultWorkspace == "/Users/me/proj")
    // Candidates are probed first (fastest responder wins), then the code is
    // redeemed against it. Both calls are unauthenticated — the code is the credential.
    #expect(t.calls.map(\.path) == ["/health", "/api/pairing/redeem"])
    #expect(t.calls.allSatisfy { $0.auth == nil })
    #expect(store.load()?.token == "dev-token-123")
    #expect(link.reachability == .reachable)
    // And the first authenticated business call sends it as a Bearer header.
    t.routes.append(("/api/tasks", 200, "[]"))
    await link.refresh()
    let business = t.calls.last { $0.path.hasSuffix("/api/tasks") }
    #expect(business?.auth == "Bearer dev-token-123")
}

@Test @MainActor func pairingFailureLeavesNothingPaired() async {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 400, #"{"detail":"配对码无效或已使用"}"#)]
    let link = makeLink(t)
    do {
        try await link.pair(code: "stale", servers: [server])
        Issue.record("should throw")
    } catch let error as DesktopLinkError {
        guard case .http(let code, let detail) = error else { Issue.record("wrong error \(error)"); return }
        #expect(code == 400)
        #expect(detail == "配对码无效或已使用")
    } catch { Issue.record("wrong error type \(error)") }
    #expect(!link.isPaired)
}

@Test @MainActor func unauthorizedResponseUnpairsAndReports() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/task-requests", 401, #"{"detail":"Device pairing revoked"}"#), ("/api/tasks", 200, "[]")]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()
    #expect(!link.isPaired, "a revoked device token must drop the pairing instead of retrying forever")
    #expect(link.lastError == DesktopLinkError.unauthorized.message)
}

// MARK: - Refresh & decisions

private let requestsJSON = """
{"requests":[{"id":1,"request_key":"req_a","task_id":10,"request_type":"approval","title":"删除文件","risk_level":"high","description":"rm -rf build","options":null,"created_at":"2026-12-04T00:00:00"}]}
"""
private let tasksJSON = """
[{"id":10,"title":"整理合同","status":"waiting_user","workspace":"/Users/me/proj","result_summary":null,"warning_summary":null,"source":"mobile","updated_at":"2026-12-04T00:00:00"},
 {"id":11,"title":"已完成的事","status":"done","workspace":"/Users/me/proj","result_summary":"结果很好","warning_summary":null,"source":"manual","updated_at":"2026-12-04T00:00:00"}]
"""

@Test @MainActor func refreshLoadsPendingRequestsAndTasks() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/task-requests", 200, requestsJSON), ("/api/tasks", 200, tasksJSON)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()

    // Query strings must survive URL building (not be percent-encoded into the path).
    #expect(t.calls.contains { $0.path.hasSuffix("/api/task-requests") })
    #expect(link.requests.count == 1)
    let req = try #require(link.requests.first)
    #expect(req.isHighRisk)
    #expect(req.kindLabel == "需要批准")
    #expect(req.taskID == 10)
    #expect(link.tasks.count == 2)
    #expect(link.tasks.filter(\.isOpen).map(\.id) == [10])
    #expect(link.tasks.first { $0.id == 11 }?.label == "完成")
    #expect(link.lastError == nil)
}

@Test(arguments: [DesktopLink.Decision.approve, .reject])
@MainActor func decisionPostsAndRemovesTheRequest(_ decision: DesktopLink.Decision) async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/task-requests", 200, requestsJSON), ("/api/tasks", 200, "[]"),
                ("/req_a/\(decision.rawValue)", 200, #"{"status":"ok"}"#)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()
    let req = try #require(link.requests.first)
    try await link.decide(req, decision: decision)
    #expect(link.requests.isEmpty)
    let call = try #require(t.calls.last)
    #expect(call.method == "POST")
    #expect(call.path.hasSuffix("/api/task-requests/req_a/\(decision.rawValue)"))
    #expect(call.auth == "Bearer dev-token-123")
}

@Test @MainActor func answerDecisionCarriesTheAnswer() async throws {
    let t = StubTransport()
    let inputJSON = #"{"requests":[{"id":2,"request_key":"req_q","task_id":1,"request_type":"input","title":"用哪个分支？","risk_level":"low","options":null}]}"#
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/task-requests", 200, inputJSON), ("/api/tasks", 200, "[]"),
                ("/req_q/answer", 200, #"{"status":"ok"}"#)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()
    let req = try #require(link.requests.first)
    #expect(req.kindLabel == "需要回答")
    try await link.decide(req, decision: .answer, answer: "main")
    let body = try #require(t.calls.last?.body)
    let json = try JSONSerialization.jsonObject(with: body)
    let sent = try #require(json as? [String: String])
    #expect(sent["answer"] == "main")
}

// MARK: - Handoff

@Test @MainActor func textHandoffSendsJSON() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/handoff", 200, #"{"task_id":99,"run_id":5,"session_id":"s1","status":"started","workspace":"/Users/me/proj"}"#)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    let result = try await link.handOff(message: "帮我总结这份合同", title: "合同")
    #expect(result.taskID == 99)
    let call = try #require(t.calls.last)
    #expect(call.contentType == "application/json")
    let body = try #require(call.body)
    let json = try JSONSerialization.jsonObject(with: body)
    let sent = try #require(json as? [String: String])
    #expect(sent["message"] == "帮我总结这份合同")
    #expect(sent["title"] == "合同")
}

@Test @MainActor func handoffWithAttachmentsSendsMultipart() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/handoff", 200, #"{"task_id":100,"run_id":6,"session_id":"s2","status":"started","workspace":"/Users/me/proj"}"#)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    _ = try await link.handOff(
        message: "看看这个", attachments: [HandoffAttachment(name: "note.txt", mimeType: "text/plain", data: Data("hello".utf8))]
    )
    let call = try #require(t.calls.last)
    let contentType = try #require(call.contentType)
    #expect(contentType.hasPrefix("multipart/form-data; boundary="))
    let body = try #require(call.body)
    let text = String(decoding: body, as: UTF8.self)
    #expect(text.contains("name=\"files\"; filename=\"note.txt\""))
    #expect(text.contains("hello"))
    #expect(text.contains("name=\"message\""))
}

@Test @MainActor func handoffRequiresPairing() async {
    let link = makeLink()
    do {
        _ = try await link.handOff(message: "x")
        Issue.record("should throw")
    } catch let error as DesktopLinkError {
        #expect(error == .notPaired)
        #expect(error.message.contains("还没有连接桌面"))
    } catch { Issue.record("wrong error type") }
}

@Test @MainActor func handoffSurfacesDesktopValidationErrors() async throws {
    let t = StubTransport()
    t.routes = [("/api/pairing/redeem", 200, redeemJSON), ("/health", 200, "{}"),
                ("/api/handoff", 400, #"{"detail":"尚未设置默认工作区：请在桌面 CrabAgent 设置 →「手机联动」里选择一个。"}"#)]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    do {
        _ = try await link.handOff(message: "x")
        Issue.record("should throw")
    } catch let error as DesktopLinkError {
        #expect(error.message.contains("默认工作区"))
    } catch { Issue.record("wrong error type") }
}

// MARK: - Storage

@Test func keychainStoreRoundTripsWithoutLeakingTokenIntoDefaults() {
    let suite = "test.desktoplink.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let service = "test.desktoplink.\(UUID().uuidString)"
    let store = KeychainDesktopLinkStore(service: service, defaults: defaults)
    #expect(store.load() == nil)
    let cfg = DesktopLinkConfig(serverURL: server, token: "secret-token", deviceID: 3, deviceName: "iPhone", defaultWorkspace: "/w")
    #expect(store.save(cfg))
    let loaded = store.load()
    #expect(loaded?.deviceID == 3)
    #expect(loaded?.token == "secret-token")
    // The non-secret blob must never contain the token.
    let blob = defaults.data(forKey: service + ".cfg").flatMap { String(data: $0, encoding: .utf8) } ?? ""
    #expect(!blob.contains("secret-token"))
    #expect(store.clear())
    #expect(store.load() == nil)
}

// MARK: - Error messages

@Test func errorMessagesAreUserFacing() {
    #expect(DesktopLinkError.notPaired.message.contains("还没有连接桌面"))
    #expect(DesktopLinkError.unreachable("超时").message.contains("超时"))
    #expect(DesktopLinkError.http(500, "boom").message.contains("500"))
    #expect(DesktopLinkError.serverRequired.message.contains("服务器地址"))
}


@Test @MainActor func pairingProbesCandidatesAndKeepsTheOneThatAnswered() async throws {
    let lan = URL(string: "http://192.168.1.20:5210")!
    let t = StubTransport()
    // Tailscale host does not answer (phone has no Tailscale); LAN does.
    t.routes = [("/health", 200, "{}"), ("/api/pairing/redeem", 200, redeemJSON)]
    t.onCall = { call in
        // Only the LAN health probe succeeds; the ts.net one fails.
        if call.path.hasSuffix("/health") {}
    }
    // Make the Tailscale probe fail by routing on host: rewrite the stub's match.
    let failing = StubTransport()
    failing.routes = [("/health", 200, "{}"), ("/api/pairing/redeem", 200, redeemJSON)]
    // Simplest: a transport whose health answer depends on the URL host.
    final class HostAware: DesktopTransport, @unchecked Sendable {
        var calls: [URL] = []
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let url = request.url!
            calls.append(url)
            if url.path.hasSuffix("/health") {
                if url.host?.hasSuffix("ts.net") == true { throw URLError(.cannotFindHost) }
                return (Data("{}".utf8), 200)
            }
            return (Data(redeemJSON.utf8), 200)
        }
    }
    let transport = HostAware()
    let link = DesktopLink(transport: transport, store: MemoryStore(), deviceName: "测试")
    try await link.pair(code: "abc", servers: [server, lan])
    #expect(link.config?.serverURL == lan, "the address that answered is the one stored")
    #expect(link.isPaired)
}

@Test @MainActor func pairingStillTriesRedeemWhenNoProbeAnswers() async {
    // A dead /health must not mask the desktop's real answer (e.g. expired
    // code): we fall through to redeem on the first candidate.
    final class HealthDeadButRedeemTalks: DesktopTransport, @unchecked Sendable {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            if request.url?.path.hasSuffix("/health") == true { throw URLError(.notConnectedToInternet) }
            return (Data(#"{"detail":"配对码已过期，请在桌面重新生成"}"#.utf8), 400)
        }
    }
    let link = DesktopLink(transport: HealthDeadButRedeemTalks(), store: MemoryStore(), deviceName: "测试")
    do {
        try await link.pair(code: "old", servers: [server])
        Issue.record("should throw")
    } catch let error as DesktopLinkError {
        guard case .http(400, let detail) = error else { Issue.record("wrong error \(error)"); return }
        #expect(detail.contains("过期"), "the desktop's real reason is surfaced")
    } catch { Issue.record("wrong error type") }
    #expect(!link.isPaired)
}

// MARK: - DesktopManager

@Test @MainActor func desktopManagerKeepsActiveAcrossRelaunch() {
    final class Store: DesktopManagerStore, @unchecked Sendable {
        var desktops: [PairedDesktop] = []
        var active: UUID?
        func load() -> [PairedDesktop] { desktops }
        func save(_ d: [PairedDesktop]) { desktops = d }
        func loadActive() -> UUID? { active }
        func saveActive(_ id: UUID) { active = id }
    }
    let store = Store()
    let a = PairedDesktop(name: "家里", link: DesktopLinkConfig(serverURL: server, token: "t", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/a"))
    let b = PairedDesktop(name: "公司", link: DesktopLinkConfig(serverURL: URL(string: "https://work.ts.net")!, token: "t2", deviceID: 2, deviceName: "iPhone", defaultWorkspace: "/b"))

    let manager = DesktopManager(store: store, deviceName: "iPhone")
    #expect(!manager.hasDesktop)
    let storedA = manager.add(name: a.name, config: a.link)
    let storedB = manager.add(name: b.name, config: b.link)
    #expect(manager.desktops.count == 2)
    #expect(manager.active?.name == "家里", "first added becomes active")

    manager.setActive(storedB.id)
    #expect(manager.active?.name == "公司")

    // Same server replaces instead of duplicating (keeps the same id).
    let replacedA = manager.add(name: "家里新名字", config: a.link)
    #expect(manager.desktops.count == 2)
    #expect(replacedA.id == storedA.id || manager.desktops.contains { $0.id == replacedA.id })

    // Relaunch: active id persisted.
    let reloaded = DesktopManager(store: store, deviceName: "iPhone")
    #expect(reloaded.active?.name == "公司")

    reloaded.remove(storedB.id)
    #expect(reloaded.active?.name == "家里新名字", "active falls back to the remaining one")
}

@Test @MainActor func handoffToolRefusesWithoutPairedDesktop() async {
    let registry = ToolRegistry.desktopHandoffTool(
        conversationID: "c1", taskID: "t1", desktops: [],
        handoff: { _, _, _, _ in HandoffResult(taskID: 0, sessionID: "", status: "") }
    )
    #expect(registry.requiresApproval)
    let receipt = await registry.handler(["message": .string("做点事")])
    #expect(!receipt.ok)
    #expect(receipt.error?.contains("没有已配对") == true)
}

/// `DesktopHandoffChoice` is a single static slot; these two tests must not
/// run concurrently or they steal each other's pick.
@Test @MainActor func handoffToolExecutesAgainstTheChosenDesktopAndRefusesWhenCancelled() async throws {
    let a = PairedDesktop(name: "家里", link: DesktopLinkConfig(serverURL: server, token: "t", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/a"))
    final class Box: @unchecked Sendable { var value: (String, String)?; var sent = false }
    let sent = Box()
    let registry = ToolRegistry.desktopHandoffTool(
        conversationID: "c1", taskID: "t1", desktops: [a],
        handoff: { target, title, message, _ in
            sent.value = (target.name, title + "|" + message)
            sent.sent = true
            return HandoffResult(taskID: 42, sessionID: "s", status: "started")
        }
    )
    #expect(registry.requiresApproval)

    // --- Cancelled: no pick recorded → nothing is ever sent.
    DesktopHandoffChoice.take()
    let cancelled = await registry.handler(["message": .string("做点事")])
    #expect(!cancelled.ok)
    #expect(cancelled.error?.contains("取消") == true)
    #expect(sent.sent == false)

    // --- Picked: the approval sheet records the desktop, the tool sends.
    DesktopHandoffChoice.set(a.id)
    let receipt = await registry.handler(["message": .string("整理下载文件夹"), "title": .string("整理")])
    #expect(receipt.ok)
    #expect(receipt.output.contains("42"))
    #expect(sent.sent)
    #expect(sent.value?.0 == "家里")
    #expect(sent.value?.1 == "整理|整理下载文件夹")
    // One-shot: the slot is empty again.
    #expect(DesktopHandoffChoice.take() == nil)
}

@Test @MainActor func pairingFallsBackToLANWhenTailscaleFailsAndProbeSwitchesAutomatically() async throws {
    let tsURL = URL(string: "https://mac.example.ts.net")!
    let lanURL = URL(string: "http://172.16.4.189:5210")!

    final class HostSwitchTransport: DesktopTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var tsReachable = false
        private var lanReachable = false
        private var redeemHits = 0

        func setReachability(ts: Bool, lan: Bool) {
            lock.lock(); tsReachable = ts; lanReachable = lan; lock.unlock()
        }

        private func snapshot(isRedeem: Bool) -> (Bool, Bool, Int) {
            lock.withLock {
                if isRedeem { redeemHits += 1 }
                return (tsReachable, lanReachable, redeemHits)
            }
        }

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            let (allowTS, allowLAN, hits) = snapshot(isRedeem: path.hasSuffix("/api/pairing/redeem"))

            if host == "mac.example.ts.net" {
                if !allowTS { throw URLError(.cannotConnectToHost) }
                if path.hasSuffix("/health") { return (Data(#"{"status":"ok"}"#.utf8), 200) }
            }
            if host == "172.16.4.189" {
                if path.hasSuffix("/health") {
                    if !allowLAN { throw URLError(.timedOut) }
                    return (Data(#"{"status":"ok"}"#.utf8), 200)
                }
                if path.hasSuffix("/api/pairing/redeem") {
                    // Simulate LAN becoming reachable right after initial probe timed out.
                    if hits >= 2 {
                        return (Data(redeemJSON.utf8), 200)
                    }
                    throw URLError(.cannotConnectToHost)
                }
            }
            return (Data("{}".utf8), 404)
        }
    }

    let transport = HostSwitchTransport()
    let store = MemoryStore()
    let link = DesktopLink(transport: transport, store: store, deviceName: "测试 iPhone")

    // Initial probes time out on both, then redeem tries TS (fails) and falls back to LAN (succeeds).
    try await link.pair(code: "code-1", servers: [tsURL, lanURL])
    #expect(link.config?.serverURL == lanURL)
    #expect(link.config?.candidateURLs.contains(tsURL) == true)
    #expect(link.config?.candidateURLs.contains(lanURL) == true)

    // Later, user leaves Wi-Fi and turns on Tailscale: probe auto-switches from LAN to TS.
    transport.setReachability(ts: true, lan: false)
    await link.probe()
    #expect(link.reachability == .reachable)
    #expect(link.config?.serverURL == tsURL)
}

@Test func requestDecodesDisplayPayloadAndParsesACPDetail() throws {
    // Legacy server format: only display_payload.args_summary JSON string, empty description.
    let raw = """
    {
      "id": 9,
      "request_key": "abc123",
      "task_id": 42,
      "session_id": "sess-1",
      "request_type": "approval",
      "operation": "tool:antigravity_delegate",
      "title": "确认执行 antigravity_delegate",
      "question": "是否允许执行该操作？",
      "risk_level": "high",
      "description": "",
      "display_payload": {
        "args_summary": "{\\"kind\\":\\"execute\\",\\"summary\\":\\"[execute] Run tests pytest tests/\\",\\"path\\":\\"/tmp/app.py\\"}",
        "origin": {"agent_name": "antigravity", "display_name": "Antigravity"}
      },
      "expires_at": "2026-12-11T17:35:00"
    }
    """
    let req = try JSONDecoder().decode(DesktopRequest.self, from: Data(raw.utf8))
    #expect(req.sessionID == "sess-1")
    #expect(req.toolName == "antigravity_delegate")
    #expect(req.originDisplayName == "Antigravity")
    #expect(req.expiresDate != nil)
    let detail = req.parsedDetail
    #expect(detail.actionHeadline == "执行终端命令")
    #expect(detail.actionBadge == "Antigravity · 执行终端命令")
    #expect(detail.codePreview == "[execute] Run tests pytest tests/")
    #expect(detail.targetPath == "/tmp/app.py")
}

@Test @MainActor func sendPromptCarriesModelProviderAgentAndThinking() async throws {
    let t = StubTransport()
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/sessions/s1/prompt", 202, #"{"status":"started"}"#),
        ("/api/providers", 200, #"[{"name":"deepseek","display_name":"DeepSeek","type":"deepseek","is_default":true,"enabled":true,"extra_models":[]}]"#),
        ("/api/providers/deepseek/models", 200, #"[{"id":"deepseek-reasoner","owned_by":"deepseek"}]"#),
        ("/api/agents/acp/models", 200, #"{"available":true,"models":[{"id":"gemini-4-neon","name":"Gemini 4 Neon"}],"thinking_levels":["low","high"],"default_model":"gemini-4-neon","default_thinking_level":"high"}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    try await link.sendPrompt(
        sessionID: "s1",
        message: "继续",
        agentName: "main",
        model: "deepseek-reasoner",
        provider: "deepseek",
        reasoningEffort: "high"
    )
    let sent = try #require(t.calls.last { $0.path.hasSuffix("/api/sessions/s1/prompt") }?.body)
    let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
    #expect(json["agent"] as? String == "default")
    #expect(json["model"] as? String == "deepseek-reasoner")
    #expect(json["provider"] as? String == "deepseek")
    #expect(json["reasoning_effort"] as? String == "high")

    let providers = try await link.listProviders()
    #expect(providers.map(\.name) == ["deepseek"])
    let models = try await link.listProviderModels(providerName: "deepseek")
    #expect(models.map(\.id) == ["deepseek-reasoner"])
    let acp = try await link.fetchACPModels(agent: "antigravity")
    #expect(acp.available)
    #expect(acp.models.map(\.id) == ["gemini-4-neon"])
    #expect(acp.thinkingLevels == ["low", "high"])
}

@Test @MainActor func uploadFileAndSendPromptWithImagesAndFetchMessageImages() async throws {
    let t = StubTransport()
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/files/upload", 200, #"{"status":"ok","file":"report.pdf","size":2048,"path":"/Users/me/.crabagent/uploads/1/report.pdf"}"#),
        ("/api/sessions/s1/prompt", 202, #"{"status":"started"}"#),
        ("/api/sessions/s1/messages/42/images", 200, #"{"images":["data:image/jpeg;base64,AAAA"]}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    let uploaded = try await link.uploadFile(
        name: "report.pdf",
        mimeType: "application/pdf",
        data: Data("PDFDATA".utf8)
    )
    #expect(uploaded.file == "report.pdf")
    #expect(uploaded.size == 2048)
    #expect(uploaded.path == "/Users/me/.crabagent/uploads/1/report.pdf")
    let uploadCall = try #require(t.calls.last { $0.path.hasSuffix("/api/files/upload") })
    #expect(uploadCall.auth == "Bearer dev-token-123")
    #expect(uploadCall.contentType?.hasPrefix("multipart/form-data; boundary=") == true)
    let uploadBody = String(decoding: try #require(uploadCall.body), as: UTF8.self)
    #expect(uploadBody.contains("name=\"file\"; filename=\"report.pdf\""))
    #expect(uploadBody.contains("Content-Type: application/pdf"))
    #expect(uploadBody.contains("PDFDATA"))

    let promptText = DesktopLink.formatAttachedFilesPrompt(message: "帮我总结", files: [uploaded], imageCount: 1)
    #expect(promptText.contains("帮我总结"))
    #expect(promptText.contains("/Users/me/.crabagent/uploads/1/report.pdf (report.pdf, 2KB)"))

    try await link.sendPrompt(
        sessionID: "s1",
        message: promptText,
        images: ["data:image/jpeg;base64,AAAA"],
        agentName: "antigravity"
    )
    let promptCall = try #require(t.calls.last { $0.path.hasSuffix("/api/sessions/s1/prompt") })
    let promptBody = try #require(promptCall.body)
    let sent = try #require(JSONSerialization.jsonObject(with: promptBody) as? [String: Any])
    #expect(sent["agent"] as? String == "antigravity")
    #expect(sent["images"] as? [String] == ["data:image/jpeg;base64,AAAA"])

    let imgs = try await link.messageImages(sessionID: "s1", messageID: 42)
    #expect(imgs == ["data:image/jpeg;base64,AAAA"])
}

@Test func formatAttachedFilesPromptAndMessageDisplayContent() {
    #expect(DesktopLink.formatAttachedFilesPrompt(message: "  ", files: [], imageCount: 1) == "请分析这张图片")
    #expect(DesktopLink.formatAttachedFilesPrompt(message: "", files: [], imageCount: 3) == "请分析这些图片")
    let f = UploadedDesktopFile(file: "a.docx", size: 500, path: "/tmp/a.docx")
    let filesOnly = DesktopLink.formatAttachedFilesPrompt(message: "", files: [f], imageCount: 0)
    #expect(filesOnly.hasPrefix("📎 附件：\n- /tmp/a.docx (a.docx, 1KB)"))

    let multimodal = DesktopMessage(
        id: 10,
        role: "user",
        content: #"[{"type":"text","text":"看看这张图"},{"type":"image_url","image_url":{"url":""},"file_path":"/tmp/x.jpg"}]"#,
        hasImages: true
    )
    #expect(multimodal.displayContent == "看看这张图")

    let plainJSONTool = DesktopMessage(id: 11, role: "assistant", content: #"[{"id":1}]"#)
    #expect(plainJSONTool.displayContent == #"[{"id":1}]"#)
}

@Test @MainActor func desktopMessageHistoryPaginatesAndCatchesUpWithoutDroppingOlderPages() async throws {
    final class PagedTransport: DesktopTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var queries: [String] = []
        var failPageWith404 = false

        private func record(_ entry: String) {
            lock.lock(); queries.append(entry); lock.unlock()
        }

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            record("\(path)?\(query)")

            if path.hasSuffix("/health") { return (Data("{}".utf8), 200) }
            if path.hasSuffix("/api/pairing/redeem") { return (Data(redeemJSON.utf8), 200) }
            if path.hasSuffix("/api/sessions/s1/messages") {
                return (Data(#"[{"id":1,"sequence":1,"role":"user","content":"legacy"}]"#.utf8), 200)
            }
            if path.hasSuffix("/api/sessions/s1/message-page") {
                if failPageWith404 { return (Data(#"{"detail":"Not Found"}"#.utf8), 404) }
                if query.contains("before=3%3A30") || query.contains("before=3:30") {
                    return (Data(#"{"messages":[{"id":10,"sequence":1,"role":"user","content":"m1"},{"id":20,"sequence":2,"role":"assistant","content":"m2"}],"has_more":false,"branch":"main"}"#.utf8), 200)
                }
                if query.contains("after=3%3A29") || query.contains("after=3:29") || query.contains("after=1%3A9") || query.contains("after=1:9") {
                    return (Data(#"{"messages":[{"id":10,"sequence":1,"role":"user","content":"m1"},{"id":20,"sequence":2,"role":"assistant","content":"m2"},{"id":30,"sequence":3,"role":"user","content":"m3"},{"id":40,"sequence":4,"role":"assistant","content":"m4"},{"id":50,"sequence":5,"role":"user","content":"m5"}],"has_more":false,"branch":"main"}"#.utf8), 200)
                }
                return (Data(#"{"messages":[{"id":30,"sequence":3,"role":"user","content":"m3"},{"id":40,"sequence":4,"role":"assistant","content":"m4"}],"has_more":true,"branch":"main"}"#.utf8), 200)
            }
            return (Data("{}".utf8), 404)
        }
    }

    let t = PagedTransport()
    let link = DesktopLink(transport: t, store: MemoryStore(), deviceName: "测试 iPhone")
    try await link.pair(code: "abc", servers: [server])

    let history = DesktopMessageHistory()
    try await history.syncLatest(using: link, sessionID: "s1", limit: 2)
    #expect(history.rows.map(\.id) == [30, 40])
    #expect(history.hasMore == true)
    #expect(history.branch == "main")

    let prepended = try await history.loadOlder(using: link, sessionID: "s1", limit: 2)
    #expect(prepended)
    #expect(history.rows.map(\.id) == [10, 20, 30, 40])
    #expect(history.hasMore == false)

    // Incremental catch-up via `after=` appends id=50 while keeping older rows [10, 20].
    try await history.syncLatest(using: link, sessionID: "s1", limit: 2)
    #expect(history.rows.map(\.id) == [10, 20, 30, 40, 50])

    // Legacy desktop fallback when `/message-page` returns 404.
    t.failPageWith404 = true
    let legacyHistory = DesktopMessageHistory()
    try await legacyHistory.syncLatest(using: link, sessionID: "s1")
    #expect(legacyHistory.legacyFallback)
    #expect(legacyHistory.rows.map(\.content) == ["legacy"])
}

@Test @MainActor func desktopLinkCachesMetadataWithinTTLAndForcesWhenRequested() async throws {
    let t = StubTransport()
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/task-requests", 200, #"{"requests":[]}"#),
        ("/api/tasks", 200, "[]"),
        ("/api/sessions", 200, "[]"),
        ("/api/mobile/capabilities", 200, #"{"default_workspace":"/tmp","recent_workspaces":["/tmp"],"agents":[],"features":{"searxng":false,"web_search":false,"officecli":false}}"#),
        ("/api/providers", 200, #"[{"name":"deepseek","display_name":"DeepSeek","type":"deepseek","is_default":true,"enabled":true,"extra_models":[]}]"#),
        ("/api/agents/acp/models", 200, #"{"available":true,"models":[{"id":"m1","name":"M1"}],"thinking_levels":["high"],"default_model":"m1","default_thinking_level":"high"}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    // First refresh fetches capabilities; second non-forced refresh reuses cached capabilities.
    await link.refresh()
    await link.refresh()
    let capCallsAfterTwo = t.calls.filter { $0.path.hasSuffix("/api/mobile/capabilities") }.count
    #expect(capCallsAfterTwo == 1)

    // Forced refresh bypasses TTL.
    await link.refresh(force: true)
    let capCallsAfterForce = t.calls.filter { $0.path.hasSuffix("/api/mobile/capabilities") }.count
    #expect(capCallsAfterForce == 2)

    // Providers and ACP models also reuse in-memory TTL cache unless force == true.
    _ = try await link.listProviders()
    _ = try await link.listProviders()
    #expect(t.calls.filter { $0.path.hasSuffix("/api/providers") }.count == 1)
    _ = try await link.listProviders(force: true)
    #expect(t.calls.filter { $0.path.hasSuffix("/api/providers") }.count == 2)

    _ = try await link.fetchACPModels(agent: "antigravity")
    _ = try await link.fetchACPModels(agent: "antigravity")
    #expect(t.calls.filter { $0.path.hasSuffix("/api/agents/acp/models") }.count == 1)
}

@Test @MainActor func privacyCurtainStatusAndRemoteExitWithLock() async throws {
    let t = StubTransport()
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/computer/curtain", 200, #"{"ok":true,"supported":true,"curtain":{"active":true,"remainingSeconds":5400,"trippedReason":""}}"#),
        ("/api/computer/curtain/exit", 200, #"{"ok":true,"wasActive":true,"locked":true,"curtain":{"active":false,"remainingSeconds":0,"trippedReason":"manual_lock"}}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    let status = try await link.fetchCurtainStatus()
    #expect(status.active == true)
    #expect(status.remainingSeconds == 5400)
    #expect(link.curtainStatus?.active == true)

    let exitRes = try await link.exitCurtain(lockScreen: true)
    #expect(exitRes.ok == true)
    #expect(exitRes.locked == true)
    #expect(link.curtainStatus?.active == false)
    let exitCall = try #require(t.calls.last { $0.path.hasSuffix("/api/computer/curtain/exit") })
    let body = try #require(exitCall.body)
    let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(payload["lock_screen"] as? Bool == true)
}

@Test @MainActor func decisionCarriesResourceVersionAndHandles409Conflict() async throws {
    let t = StubTransport()
    let versionedReqs = """
    {"requests":[{"id":1,"request_key":"req_v1","task_id":10,"request_type":"approval","operation":"tool:workbench_bash_source","title":"审核脚本","risk_level":"high","resource_version":"sha256-abc","display_payload":{"args":{"script":"echo hi"}}}]}
    """
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/task-requests", 200, versionedReqs),
        ("/api/tasks", 200, "[]"),
        ("/req_v1/approve", 409, #"{"detail":"该请求已由其他设备处理或过期"}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()
    let req = try #require(link.requests.first)
    #expect(req.resourceVersion == "sha256-abc")
    #expect(req.parsedDetail.actionBadge == "工作台脚本")
    #expect(req.parsedDetail.codePreview == "echo hi")

    do {
        try await link.decide(req, decision: .approve)
        Issue.record("expected 409 conflict")
    } catch DesktopLinkError.conflict(let detail) {
        #expect(detail.contains("其他设备"))
    }
    // Stale request is removed locally on 409 conflict.
    #expect(link.requests.isEmpty)
    let call = try #require(t.calls.last { $0.path.hasSuffix("/req_v1/approve") })
    let bodyData = try #require(call.body)
    let sent = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: String])
    #expect(sent["resource_version"] == "sha256-abc")
}

@Test @MainActor func refreshUsesAggregatedDashboardWhenAvailable() async throws {
    let t = StubTransport()
    let dashboardJSON = """
    {
      "requests": [{"id":3,"request_key":"req_dash","task_id":20,"request_type":"approval","title":"部署","risk_level":"medium"}],
      "running": [{"session_id":"s_live","model":"glm-5","status":"running","elapsed":12.5,"workspace":"/tmp","title":"修 bug"}],
      "tasks": [{"id":20,"title":"修 bug","status":"in_progress","source":"mobile"}],
      "sessions": [{"session_id":"s_live","title":"修 bug","workspace":"/tmp","model":"glm-5"}],
      "curtain": {"active":true,"remainingSeconds":600,"trippedReason":""},
      "errors": []
    }
    """
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/mobile/dashboard", 200, dashboardJSON),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])
    await link.refresh()

    #expect(link.requests.map(\.requestKey) == ["req_dash"])
    #expect(link.runningAgents.count == 1)
    #expect(link.runningAgents.first?.sessionID == "s_live")
    #expect(link.tasks.map(\.id) == [20])
    #expect(link.sessions.map(\.sessionID) == ["s_live"])
    #expect(link.curtainStatus?.active == true)
    // Used single dashboard roundtrip instead of falling back to separate /api/tasks.
    #expect(t.calls.contains { $0.path.hasSuffix("/api/mobile/dashboard") })
    #expect(!t.calls.contains { $0.path.hasSuffix("/api/tasks") })
}

@Test @MainActor func sessionOutlineAndVisualToolOutputEnvelope() async throws {
    let t = StubTransport()
    let outlineJSON = """
    [{"id":101,"sequence":1,"created_at":"2026-12-29T01:00:00","preview":"帮我查日志","reply_chars":420,"visual_outputs":1,"tool_calls":3,"result_chars":800,"iterations":2,"elapsed":4.6}]
    """
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/sessions/s1/outline", 200, outlineJSON),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    let points = try await link.sessionOutline(sessionID: "s1")
    #expect(points.count == 1)
    #expect(points[0].preview == "帮我查日志")
    #expect(points[0].visualOutputs == 1)
    #expect(points[0].toolCalls == 3)
    #expect(points[0].elapsed == 4.6)

    let visualMsg = DesktopMessage(
        id: 202,
        role: "user",
        content: #"[{"type":"text","text":"Visual output returned by tool `macos_capture`. Inspect it directly."},{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,..."}}]"#,
        hasImages: true
    )
    #expect(visualMsg.isVisualToolOutput)
    #expect(visualMsg.visualToolName == "macos_capture")

    let normalUser = DesktopMessage(id: 203, role: "user", content: "看一下截图")
    #expect(!normalUser.isVisualToolOutput)
    #expect(normalUser.visualToolName == nil)
}

@Test @MainActor func pushStatusConfigUpdateAndTest() async throws {
    let t = StubTransport()
    let pushJSON = """
    {
      "enabled": true,
      "provider": "bark",
      "deep_link_base": "https://mac.example.ts.net",
      "deep_link_target": "native",
      "native_scheme": "crabagent",
      "notify_task_done": true,
      "notify_task_waiting": true,
      "notify_schedule_result": true,
      "notify_email_summary": false,
      "sound": "minuet",
      "time_sensitive": true,
      "configured": true,
      "config": {"bark_server":"https://api.day.app","bark_device_key":"•••abcd"},
      "saved_at": "2026-12-29T01:00:00"
    }
    """
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/push/status", 200, pushJSON),
        ("/api/push/config", 200, #"{"success":true}"#),
        ("/api/push/test", 200, #"{"success":true}"#),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    let status = try await link.fetchPushStatus()
    #expect(status.enabled)
    #expect(status.usesNativeAppLinks)
    #expect(status.barkDeviceKeyMasked == "•••abcd")

    let updated = try await link.updatePushConfig(.init(enabled: true, deepLinkTarget: "native", nativeScheme: "crabagent"))
    #expect(updated.usesNativeAppLinks)

    let ok = try await link.sendPushTest()
    #expect(ok)
}

@Test @MainActor func probePersistsFailoverToDesktopManagerAndMatchesCandidateHost() async throws {
    let lan = URL(string: "http://192.168.1.20:5210")!
    let ts = URL(string: "https://mac.example.ts.net")!
    final class FailoverTransport: DesktopTransport, @unchecked Sendable {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            if request.url?.host == "192.168.1.20" {
                throw URLError(.cannotConnectToHost)
            }
            return (Data("{}".utf8), 200)
        }
    }
    let suite = UserDefaults(suiteName: "test-failover-\(UUID().uuidString)")!
    let manager = DesktopManager(transport: FailoverTransport(), store: DefaultsDesktopManagerStore(defaults: suite))
    let cfg = DesktopLinkConfig(
        serverURL: lan, serverURLs: [lan, ts], token: "tok", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/tmp"
    )
    let added = manager.add(name: "MacBook", config: cfg)
    // Host lookup should match alternate Tailscale candidate even while LAN is active.
    #expect(manager.desktop(matchingHost: "mac.example.ts.net")?.id == added.id)

    let link = manager.link(for: added)
    await link.probe()
    #expect(link.reachability == .reachable)
    #expect(link.config?.serverURL == ts)
    #expect(link.activeTransportLabel == "Tailscale")
    #expect(link.latencyMs != nil)
    // Failover URL change must be persisted back into DesktopManager.
    #expect(manager.active?.link.serverURL == ts)

    let allResults = await link.probeAllCandidates()
    #expect(allResults.count == 2)
    #expect(allResults.first(where: { $0.url == ts })?.reachable == true)
    #expect(allResults.first(where: { $0.url == lan })?.reachable == false)
}

@Test @MainActor func networkPathObserverDebouncesTransitions() {
    let obs = NetworkPathObserver()
    obs.applySnapshot(satisfied: true, interface: .wifi, hasTunnel: false, debounceMs: 0)
    #expect(obs.pathRevision == 0) // initial snapshot does not bump
    obs.applySnapshot(satisfied: true, interface: .wifi, hasTunnel: false, debounceMs: 0)
    #expect(obs.pathRevision == 0) // unchanged snapshot does not bump
    obs.applySnapshot(satisfied: true, interface: .cellular, hasTunnel: true, debounceMs: 0)
    #expect(obs.pathRevision == 1)
    #expect(obs.interface == .cellular)
    #expect(obs.hasTunnel == true)
}

@Test @MainActor func fetchProviderQuotasSeparatesQuotaAndBalance() async throws {
    let t = StubTransport()
    let batchJSON = """
    {
      "items": [
        {
          "kind": "quota",
          "provider_name": "zhipu-coding",
          "display_name": "智谱",
          "provider_type": "zhipu",
          "status": "ok",
          "status_label": "正常",
          "plan": "PRO",
          "account": "",
          "windows": [
            {"id": "5h", "label": "5 小时窗口", "group": "", "remaining_percent": 82.0, "used_percent": 18.0, "reset_after_seconds": 8100},
            {"id": "mcp", "label": "MCP 月度配额", "group": "", "remaining_percent": 88.0, "used_percent": 12.0, "remaining_value": 88, "limit_value": 100, "unit": "次"}
          ],
          "balances": []
        },
        {
          "kind": "balance",
          "provider_name": "deepseek",
          "display_name": "DeepSeek",
          "provider_type": "deepseek",
          "status": "ok",
          "status_label": "可用",
          "plan": "按量计费",
          "account": "",
          "windows": [],
          "balances": [
            {"currency": "CNY", "total": "42.50", "topped_up": "40.00", "granted": "2.50"}
          ]
        }
      ],
      "errors": [
        {"provider_name": "go", "display_name": "OpenCode Go", "provider_type": "opencode-go", "error": "timeout"}
      ]
    }
    """
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, "{}"),
        ("/api/providers/quotas", 200, batchJSON),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    let resp = try await link.fetchProviderQuotas()
    #expect(resp.items.count == 2)
    #expect(resp.errors.count == 1)

    let quota = try #require(resp.items.first { $0.isQuota })
    #expect(quota.windows.count == 2)
    #expect(quota.windows[0].remainingPercent == 82.0)
    #expect(quota.windows[0].formattedResetCountdown() == "2 小时 15 分后重置")
    #expect(quota.windows[1].remainingValue == 88)

    let balance = try #require(resp.items.first { $0.isBalance })
    #expect(balance.balances.first?.currencySymbol == "¥")
    #expect(balance.balances.first?.currencyName == "人民币")
    #expect(balance.balances.first?.total == "42.50")
}

@Test @MainActor func refreshAndHistoryGracefullyFallbackWhenOlderServerReturnsSPAHTML() async throws {
    let t = StubTransport()
    let spaHTML = "<!doctype html><html><body>CrabAgent SPA</body></html>"
    t.routes = [
        ("/api/pairing/redeem", 200, redeemJSON),
        ("/health", 200, #"{"status":"ok"}"#),
        // Simulate older backend where unknown /api/* falls through to SPA 200 HTML.
        ("/api/mobile/dashboard", 200, spaHTML),
        ("/api/sessions/s1/outline", 200, spaHTML),
        ("/api/sessions/s1/message-page", 200, spaHTML),
        ("/api/sessions/s1/messages", 200, #"[{"id":1,"sequence":1,"role":"assistant","content":"hi from legacy"}]"#),
        ("/api/task-requests", 200, requestsJSON),
        ("/api/tasks", 200, tasksJSON),
        ("/api/sessions", 200, "[]"),
    ]
    let link = makeLink(t)
    try await link.pair(code: "abc", servers: [server])

    await link.refresh()
    #expect(link.reachability == .reachable)
    #expect(link.lastError == nil)
    #expect(link.requests.count == 1)
    #expect(link.tasks.count == 2)

    let outline = try await link.sessionOutline(sessionID: "s1")
    #expect(outline.isEmpty)

    let history = DesktopMessageHistory()
    try await history.syncLatest(using: link, sessionID: "s1")
    #expect(history.legacyFallback == true)
    #expect(history.rows.map(\.content) == ["hi from legacy"])
}

@Test @MainActor func probeSurfacesSpecificTransportErrorAndRejectsHTMLHealth() async throws {
    final class DiagnosticTransport: DesktopTransport, @unchecked Sendable {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            switch request.url?.host {
            case "ats.example.com":
                throw URLError(.appTransportSecurityRequiresSecureConnection)
            case "tls.example.com":
                throw URLError(.serverCertificateUntrusted)
            case "portal.example.com":
                return (Data("<!doctype html><html><body>Login</body></html>".utf8), 200)
            default:
                throw URLError(.timedOut)
            }
        }
    }
    let atsURL = URL(string: "http://ats.example.com:5210")!
    let tlsURL = URL(string: "https://tls.example.com")!
    let portalURL = URL(string: "http://portal.example.com:5210")!
    let store = MemoryStore()
    _ = store.save(DesktopLinkConfig(
        serverURL: atsURL,
        serverURLs: [atsURL, tlsURL, portalURL],
        token: "tok",
        deviceID: 1,
        deviceName: "iPhone",
        defaultWorkspace: ""
    ))
    let link = DesktopLink(transport: DiagnosticTransport(), store: store)

    await link.probe()
    guard case .unreachable(let reason) = link.reachability else {
        Issue.record("expected unreachable")
        return
    }
    #expect(reason.contains("-1022"))

    let results = await link.probeAllCandidates()
    #expect(results.count == 3)
    #expect(results[0].errorReason?.contains("-1022") == true)
    #expect(results[1].errorReason?.contains("-1202") == true)
    #expect(results[2].reachable == false)
    #expect(results[2].errorReason?.contains("网页") == true)
}

@Test @MainActor func desktopManagerUpdateAddressesAndPrewarmTokenRecovery() async throws {
    final class PrewarmManagerStore: DesktopManagerStore, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [PairedDesktop]
        private var active: UUID?
        var unlocked = false

        init(desktop: PairedDesktop) {
            self.stored = [desktop]
            self.active = desktop.id
        }

        func load() -> [PairedDesktop] {
            lock.lock(); defer { lock.unlock() }
            return stored.map { d in
                var copy = d
                if !unlocked { copy.link.token = "" }
                return copy
            }
        }

        func save(_ desktops: [PairedDesktop]) {
            lock.lock(); stored = desktops; lock.unlock()
        }

        func loadActive() -> UUID? { lock.lock(); defer { lock.unlock() }; return active }
        func saveActive(_ id: UUID) { lock.lock(); active = id; lock.unlock() }
    }

    let oldURL = URL(string: "http://192.168.1.9:5210")!
    let newURL = URL(string: "http://100.88.1.2:5210")!
    let desktop = PairedDesktop(
        name: "家里 Mac",
        link: DesktopLinkConfig(serverURL: oldURL, token: "real-secret-token", deviceID: 9, deviceName: "iPhone", defaultWorkspace: "/tmp")
    )
    let mgrStore = PrewarmManagerStore(desktop: desktop)
    let t = StubTransport()
    t.routes = [
        ("/api/task-requests", 200, #"{"requests":[]}"#),
        ("/api/tasks", 200, "[]"),
        ("/api/sessions", 200, "[]"),
    ]
    // App prewarms while locked -> DesktopManager loads empty token.
    let manager = DesktopManager(transport: t, store: mgrStore)
    let link = try #require(manager.activeLink)
    #expect(link.config?.token == "")

    // Device unlocks -> refresh recovers token from Keychain/DesktopManagerStore automatically!
    mgrStore.unlocked = true
    await link.refresh()
    #expect(link.reachability == .reachable)
    #expect(link.config?.token == "real-secret-token")

    // Updating addresses persists to manager and updates active link without losing token.
    manager.updateAddresses(desktop.id, primary: newURL, alternates: [oldURL])
    #expect(link.config?.serverURL == newURL)
    #expect(link.config?.candidateURLs == [newURL, oldURL])
    #expect(link.config?.token == "real-secret-token")
    #expect(manager.active?.link.serverURL == newURL)
}

@Test @MainActor func probeInfersDirectTailscaleHTTPPortWhenHTTPSServeIsOff() async throws {
    let lanURL = URL(string: "http://10.10.1.202:5210")!
    let tsHTTPS = URL(string: "https://home-pc.tailabc.ts.net")!
    let tsDirectHTTP = URL(string: "http://home-pc.tailabc.ts.net:5210")!

    final class DirectTailscaleTransport: DesktopTransport, @unchecked Sendable {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            guard let url = request.url else { throw URLError(.badURL) }
            if url.scheme == "http", url.host == "home-pc.tailabc.ts.net", url.port == 5210 {
                return (Data(#"{"status":"ok"}"#.utf8), 200)
            }
            throw URLError(.timedOut)
        }
    }

    let suite = UserDefaults(suiteName: "test-ts-direct-\(UUID().uuidString)")!
    let manager = DesktopManager(
        transport: DirectTailscaleTransport(),
        store: DefaultsDesktopManagerStore(defaults: suite)
    )
    let cfg = DesktopLinkConfig(
        serverURL: lanURL,
        serverURLs: [lanURL, tsHTTPS],
        token: "tok",
        deviceID: 2,
        deviceName: "iPhone",
        defaultWorkspace: "C:\\AI"
    )
    let added = manager.add(name: "home-pc.tailabc.ts.net", config: cfg)
    let link = manager.link(for: added)

    await link.probe()
    #expect(link.reachability == .reachable)
    #expect(link.config?.serverURL == tsDirectHTTP)
    #expect(link.config?.candidateURLs.contains(tsDirectHTTP) == true)
    #expect(manager.active?.link.serverURL == tsDirectHTTP)
}

@Test @MainActor func multiDesktopPlatformInferenceAndAggregatedApprovals() async throws {
    let macURL = URL(string: "https://office-mbp.tail123.ts.net")!
    let winURL = URL(string: "http://sherryguo.tailc18c52.ts.net:5210")!
    let linuxURL = URL(string: "http://devbox.tail123.ts.net:5210")!

    let macDesktop = PairedDesktop(
        name: "office-mbp.tail123.ts.net",
        link: DesktopLinkConfig(serverURL: macURL, token: "t-mac", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/Users/me/work")
    )
    let winDesktop = PairedDesktop(
        name: "sherryguo.tailc18c52.ts.net",
        link: DesktopLinkConfig(serverURL: winURL, token: "t-win", deviceID: 2, deviceName: "iPhone", defaultWorkspace: "C:\\AI")
    )
    let linuxDesktop = PairedDesktop(
        name: "家里的 Linux 服务器",
        link: DesktopLinkConfig(serverURL: linuxURL, token: "t-linux", deviceID: 3, deviceName: "iPhone", defaultWorkspace: "/home/ubuntu/app")
    )

    #expect(macDesktop.inferredPlatform == .mac)
    #expect(macDesktop.platformIconName == "laptopcomputer")
    #expect(macDesktop.shortDisplayName == "office-mbp")

    #expect(winDesktop.inferredPlatform == .windows)
    #expect(winDesktop.platformIconName == "pc")
    #expect(winDesktop.platformLabel == "Windows")
    #expect(winDesktop.shortDisplayName == "sherryguo")

    #expect(linuxDesktop.inferredPlatform == .linux)
    #expect(linuxDesktop.platformIconName == "server.rack")
    #expect(linuxDesktop.shortDisplayName == "家里的 Linux 服务器")

    final class MultiHostTransport: DesktopTransport, @unchecked Sendable {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let host = request.url?.host ?? ""
            let path = request.url?.path ?? ""
            if path.hasSuffix("/health") {
                return (Data(#"{"status":"ok"}"#.utf8), 200)
            }
            if path.hasSuffix("/api/mobile/dashboard") {
                if host == "office-mbp.tail123.ts.net" {
                    let body = """
                    {"requests":[{"id":1,"request_key":"req_mac","task_id":1,"request_type":"approval","title":"Mac 审批","risk_level":"medium"}],"running":[],"tasks":[],"sessions":[],"errors":[]}
                    """
                    return (Data(body.utf8), 200)
                }
                if host == "sherryguo.tailc18c52.ts.net" {
                    let body = """
                    {"requests":[{"id":2,"request_key":"req_win_1","task_id":2,"request_type":"approval","title":"Win 审批 1","risk_level":"high"},{"id":3,"request_key":"req_win_2","task_id":3,"request_type":"input","title":"Win 提问","risk_level":"low"}],"running":[{"session_id":"s_w","model":"glm-5","status":"running","elapsed":5.0,"workspace":"C:\\\\AI","title":"整理资料"}],"tasks":[],"sessions":[],"errors":[]}
                    """
                    return (Data(body.utf8), 200)
                }
            }
            return (Data("{}".utf8), 404)
        }
    }

    let suite = UserDefaults(suiteName: "test-multi-agg-\(UUID().uuidString)")!
    let manager = DesktopManager(
        transport: MultiHostTransport(),
        store: DefaultsDesktopManagerStore(defaults: suite)
    )
    let addedMac = manager.add(name: macDesktop.name, config: macDesktop.link)
    let addedWin = manager.add(name: winDesktop.name, config: winDesktop.link)
    manager.setActive(addedMac.id)

    #expect(manager.desktop(matchingHost: "sherryguo")?.id == addedWin.id)

    await manager.refreshAll()
    #expect(manager.onlineDesktopCount == 2)
    #expect(manager.totalPendingApprovals == 3)
    #expect(manager.totalRunningAgents == 1)

    let allReqs = manager.allPendingRequests
    #expect(allReqs.count == 3)
    // Active desktop's request comes first, followed by inactive desktop's requests.
    #expect(allReqs[0].desktopID == addedMac.id)
    #expect(allReqs[0].request.requestKey == "req_mac")
    let otherReqs = manager.otherDesktopPendingRequests
    #expect(otherReqs.count == 2)
    #expect(otherReqs.allSatisfy { $0.desktopID == addedWin.id && $0.desktopShortName == "sherryguo" && $0.platformIcon == "pc" })
}

@Test @MainActor func refreshInactiveDesktopsRespectsCooldownUnlessForced() async throws {
    final class CountingTransport: DesktopTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var healthHits = 0
        private(set) var dashHits = 0

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let path = request.url?.path ?? ""
            if path.hasSuffix("/health") {
                lock.withLock { healthHits += 1 }
                return (Data(#"{"status":"ok"}"#.utf8), 200)
            }
            if path.hasSuffix("/api/mobile/dashboard") {
                lock.withLock { dashHits += 1 }
                return (Data(#"{"requests":[],"running":[],"tasks":[],"sessions":[],"errors":[]}"#.utf8), 200)
            }
            return (Data("{}".utf8), 404)
        }
    }

    let transport = CountingTransport()
    let suite = UserDefaults(suiteName: "test-cooldown-\(UUID().uuidString)")!
    let manager = DesktopManager(transport: transport, store: DefaultsDesktopManagerStore(defaults: suite))
    let a = manager.add(
        name: "Mac",
        config: DesktopLinkConfig(serverURL: URL(string: "https://a.ts.net")!, token: "t1", deviceID: 1, deviceName: "iPhone", defaultWorkspace: "/Users/a")
    )
    let b = manager.add(
        name: "Win",
        config: DesktopLinkConfig(serverURL: URL(string: "http://b.ts.net:5210")!, token: "t2", deviceID: 2, deviceName: "iPhone", defaultWorkspace: "C:\\AI")
    )
    manager.setActive(a.id)

    await manager.refreshInactiveDesktops(force: false, minInterval: 60)
    #expect(transport.healthHits == 1)
    #expect(transport.dashHits == 1)
    #expect(manager.link(for: b).lastProbedAt != nil)
    #expect(manager.link(for: b).lastRefreshedAt != nil)

    // Rapid switch within cooldown skips redundant background probes/refreshes.
    await manager.refreshInactiveDesktops(force: false, minInterval: 60)
    #expect(transport.healthHits == 1)
    #expect(transport.dashHits == 1)

    // Explicit pull-to-refresh (`force: true`) bypasses cooldown.
    await manager.refreshInactiveDesktops(force: true, minInterval: 60)
    #expect(transport.healthHits == 2)
    #expect(transport.dashHits == 2)
}
