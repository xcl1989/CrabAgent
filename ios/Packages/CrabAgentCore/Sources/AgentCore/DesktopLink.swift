import Foundation

// MARK: - Pairing payload

public enum PairingQR {
    /// `crabagent://pair?code=<code>&server=<url>&server=<url>`.
    ///
    /// The desktop lists every address it is reachable at, best first
    /// (Tailscale HTTPS, then LAN). The phone probes them in order and keeps
    /// the first that answers — the user never picks one.
    public static func parse(_ url: URL) throws -> (code: String, servers: [URL]) {
        guard url.scheme?.lowercased() == "crabagent", url.host?.lowercased() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw DesktopLinkError.badQR }
        let servers = items.filter { $0.name == "server" }.compactMap { $0.value }.compactMap(URL.init(string:))
        return (code, servers)
    }
}

// MARK: - Transport

/// Thin JSON client over `URLSession`. Injected so tests use a stub.
public protocol DesktopTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

public struct URLSessionDesktopTransport: DesktopTransport {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 90
        return URLSession(configuration: cfg)
    }()

    public init() {}

    /// Drops stale keep-alive sockets after Wi-Fi ↔ 5G or Tailscale tunnel transitions.
    public static func resetConnections() {
        session.reset {}
    }

    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await Self.session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, status)
        } catch let err as URLError
            where err.code == .networkConnectionLost && (request.httpMethod ?? "GET").uppercased() == "GET"
        {
            // Retry once on stale keep-alive drops (-1005) for idempotent GET requests.
            let (data, response) = try await Self.session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, status)
        }
    }
}

/// Owns the saved pairing and every desktop call. `@MainActor` because views
/// observe it; the network work itself hops off the main actor.
@MainActor
@Observable
public final class DesktopLink {
    public private(set) var config: DesktopLinkConfig?
    public private(set) var reachability: Reachability = .checking
    public private(set) var lastError: String?
    public private(set) var requests: [DesktopRequest] = []
    public private(set) var runningAgents: [DesktopRunningAgent] = []
    public private(set) var tasks: [DesktopTask] = []
    public private(set) var capabilities: DesktopCapabilities?
    public private(set) var curtainStatus: DesktopCurtainStatus?
    public private(set) var sessions: [DesktopSessionSummary] = []
    public private(set) var cachedProviders: [DesktopProviderInfo] = []
    public private(set) var latencyMs: Int?
    public private(set) var lastProbedAt: Date?
    public private(set) var lastRefreshedAt: Date?
    public private(set) var isRefreshing = false

    /// Called when `probe()` / failover switches the active `serverURL` so
    /// `DesktopManager` can persist the newly working address.
    public var onConfigChanged: ((DesktopLinkConfig) -> Void)?

    public var isPaired: Bool { config != nil }

    public var activeTransportLabel: String {
        guard let url = config?.serverURL else { return "未连接" }
        return Self.transportLabel(for: url)
    }

    public nonisolated static func transportLabel(for url: URL) -> String {
        let host = (url.host ?? "").lowercased()
        if host.hasSuffix(".ts.net") || host.hasPrefix("100.") { return "Tailscale" }
        if host == "localhost" || host.hasPrefix("127.") || host.hasPrefix("192.168.")
            || host.hasPrefix("10.") || host.hasSuffix(".local") || url.scheme?.lowercased() == "http" {
            return "局域网"
        }
        return "远程"
    }

    private static let metadataTTL: TimeInterval = 300
    private var capabilitiesFetchedAt: Date?
    private var providersFetchedAt: Date?
    private var acpModelsCache: [String: (models: DesktopACPModels, fetchedAt: Date)] = [:]
    private var refreshPendingForce = false
    private let transport: any DesktopTransport
    private let store: any DesktopLinkStore
    private let deviceName: String

    public init(transport: any DesktopTransport = URLSessionDesktopTransport(),
                store: any DesktopLinkStore = KeychainDesktopLinkStore(),
                deviceName: String = "iPhone") {
        self.transport = transport
        self.store = store
        self.deviceName = deviceName
        config = store.load()
    }

    // MARK: Pairing

    /// Redeem a scanned code against the first reachable address.
    ///
    /// Unauthenticated by design — the code is the credential. Candidates are
    /// probed with `/health` in parallel and the fastest responder wins. If the
    /// probe times out (for example while iOS presents the Local Network
    /// permission sheet), redeem still tries every candidate in order instead
    /// of giving up after `servers[0]`.
    public func pair(code: String, servers: [URL]) async throws {
        var uniqueServers: [URL] = []
        for s in servers where !uniqueServers.contains(s) { uniqueServers.append(s) }
        guard !uniqueServers.isEmpty else { throw DesktopLinkError.serverRequired }

        let ordered: [URL]
        if let fastest = await firstReachable(uniqueServers, timeout: 4.0) {
            ordered = [fastest] + uniqueServers.filter { $0 != fastest }
        } else {
            ordered = uniqueServers
        }

        let body = try JSONSerialization.data(withJSONObject: ["code": code, "device_name": deviceName])
        struct Redeem: Codable {
            let accessToken: String
            let deviceID: Int
            let serverURL: String?
            let serverURLs: [String]?
            let defaultWorkspace: String?
            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case deviceID = "device_id"
                case serverURL = "server_url"
                case serverURLs = "server_urls"
                case defaultWorkspace = "default_workspace"
            }
        }

        var failures: [String] = []
        for candidate in ordered {
            do {
                let req = try makeRequest(
                    path: "/api/pairing/redeem",
                    method: "POST",
                    body: body,
                    base: candidate,
                    auth: false,
                    timeout: ordered.count > 1 ? 8 : 15
                )
                let (data, status) = try await transport.send(req)
                if status == 0 {
                    failures.append("\(candidate.host ?? candidate.absoluteString)：无响应")
                    continue
                }
                guard status == 200 else {
                    // Server actually answered (e.g. invalid/expired code) — surface
                    // the real server error immediately instead of masking it.
                    throw mapFailure(status, data)
                }
                let decoded = try decode(Redeem.self, from: data)
                let returnedURLs = (decoded.serverURLs ?? []).compactMap(URL.init(string:))
                var allURLs = [candidate]
                for u in uniqueServers + returnedURLs where !allURLs.contains(u) { allURLs.append(u) }
                let cfg = DesktopLinkConfig(
                    serverURL: candidate,
                    serverURLs: allURLs,
                    token: decoded.accessToken,
                    deviceID: decoded.deviceID,
                    deviceName: deviceName,
                    defaultWorkspace: decoded.defaultWorkspace ?? ""
                )
                guard store.save(cfg) else { throw DesktopLinkError.invalidResponse }
                config = cfg
                lastError = nil
                reachability = .reachable
                return
            } catch let err as DesktopLinkError {
                throw err
            } catch {
                failures.append("\(candidate.host ?? candidate.absoluteString)：\(error.localizedDescription)")
            }
        }
        throw DesktopLinkError.unreachable("已尝试 \(failures.joined(separator: "；"))")
    }

    public func unpair() {
        _ = store.clear()
        config = nil
        requests = []
        runningAgents = []
        tasks = []
        capabilities = nil
        curtainStatus = nil
        sessions = []
        cachedProviders = []
        latencyMs = nil
        lastProbedAt = nil
        lastRefreshedAt = nil
        capabilitiesFetchedAt = nil
        providersFetchedAt = nil
        acpModelsCache = [:]
        reachability = .unreachable("未配对")
    }

    /// Human-readable Chinese diagnostic for underlying transport/network errors
    /// so UI never hides ATS/TLS/DNS/timeout/local-network failures behind generic text.
    public nonisolated static func describeTransportError(_ error: any Error) -> String {
        if let linkErr = error as? DesktopLinkError {
            switch linkErr {
            case .unreachable(let why): return why
            default: return linkErr.message
            }
        }
        if let urlErr = error as? URLError {
            let code = urlErr.errorCode
            if let underlying = urlErr.userInfo[NSUnderlyingErrorKey] as? NSError,
               underlying.domain == NSPOSIXErrorDomain,
               underlying.code == 65 || underlying.code == 1 {
                return "本地网络受限或路由不可达（请检查系统设置→本地网络权限）"
            }
            switch urlErr.code {
            case .appTransportSecurityRequiresSecureConnection:
                return "被 iOS 安全策略拦截（ATS -1022）"
            case .timedOut:
                return "连接超时 (-1001)"
            case .cannotFindHost:
                return "域名无法解析 (-1003)"
            case .cannotConnectToHost:
                return "无法连接端口 (-1004)"
            case .networkConnectionLost:
                return "连接中断 (-1005)"
            case .dnsLookupFailed:
                return "DNS 查询失败 (-1006)"
            case .notConnectedToInternet:
                return "当前无网络 (-1009)"
            case .secureConnectionFailed, .serverCertificateHasBadDate,
                 .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid:
                return "HTTPS 证书校验失败 (\(code))"
            case .clientCertificateRejected, .clientCertificateRequired:
                return "HTTPS 客户端证书被拒 (\(code))"
            default:
                return "\(urlErr.localizedDescription) (\(code))"
            }
        }
        let nsErr = error as NSError
        if nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == 65 || nsErr.code == 1) {
            return "本地网络受限或路由不可达（请检查系统设置→本地网络权限）"
        }
        return error.localizedDescription
    }

    private nonisolated static func normalizedBasePath(_ rawPath: String) -> String {
        var trimmed = rawPath
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    private nonisolated static func looksLikeHTML(_ data: Data) -> Bool {
        guard let head = String(data: data.prefix(96), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() else { return false }
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html") || head.hasPrefix("<head")
    }

    private nonisolated static func probeOne(
        _ server: URL,
        transport: any DesktopTransport,
        timeout: TimeInterval
    ) async -> (reachable: Bool, latencyMs: Int?, errorReason: String?) {
        guard var comps = URLComponents(url: server, resolvingAgainstBaseURL: false) else {
            return (false, nil, "地址格式无效")
        }
        comps.path = normalizedBasePath(comps.path) + "/health"
        guard let url = comps.url else {
            return (false, nil, "地址格式无效")
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, status) = try await transport.send(req)
            let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
            if status == 200 {
                if looksLikeHTML(data) {
                    return (false, nil, "返回了网页而非服务接口（请检查地址或代理）")
                }
                return (true, ms, nil)
            }
            if status == 0 {
                return (false, nil, "无响应")
            }
            return (false, nil, "HTTP \(status)")
        } catch {
            return (false, nil, describeTransportError(error))
        }
    }

    /// Update the active and alternate server addresses for an already-paired Mac
    /// without discarding its device token or forcing a QR re-scan.
    public func updateAddresses(primary: URL, alternates: [URL] = []) {
        guard var cfg = config else { return }
        var merged = [primary]
        for u in alternates where !merged.contains(u) { merged.append(u) }
        cfg.serverURL = primary
        cfg.serverURLs = merged
        _ = store.save(cfg)
        config = cfg
        lastError = nil
        onConfigChanged?(cfg)
    }

    /// Probe candidates concurrently; return the first that answers /health along with RTT ms.
    private func firstReachableWithLatency(_ servers: [URL], timeout: TimeInterval = 8.0) async -> (URL, Int)? {
        guard !servers.isEmpty else { return nil }
        return await withTaskGroup(of: (URL, Bool, Int?).self) { group in
            for server in servers {
                group.addTask { [transport] in
                    let res = await Self.probeOne(server, transport: transport, timeout: timeout)
                    return (server, res.reachable, res.latencyMs)
                }
            }
            for await (server, ok, ms) in group where ok {
                group.cancelAll()
                return (server, ms ?? 1)
            }
            return nil
        }
    }

    private func firstReachable(_ servers: [URL], timeout: TimeInterval = 8.0) async -> URL? {
        await firstReachableWithLatency(servers, timeout: timeout)?.0
    }

    /// Probes every candidate URL concurrently and returns reachability + latency + error reason
    /// in candidate order (for Settings connection diagnostics).
    public func probeAllCandidates(timeout: TimeInterval = 8.0) async -> [DesktopCandidateProbeResult] {
        guard let cfg = config else { return [] }
        let candidates = cfg.candidateURLs
        let activeURL = cfg.serverURL
        let raw = await withTaskGroup(of: (Int, DesktopCandidateProbeResult).self) { group in
            for (idx, server) in candidates.enumerated() {
                group.addTask { [transport] in
                    let res = await Self.probeOne(server, transport: transport, timeout: timeout)
                    return (idx, DesktopCandidateProbeResult(
                        url: server,
                        reachable: res.reachable,
                        latencyMs: res.latencyMs,
                        isActive: server == activeURL,
                        transportLabel: Self.transportLabel(for: server),
                        errorReason: res.errorReason
                    ))
                }
            }
            var out: [(Int, DesktopCandidateProbeResult)] = []
            for await item in group { out.append(item) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return raw
    }

    // MARK: Reachability

    /// Cheap liveness check. Probes all saved candidate addresses concurrently
    /// (with an 8s timeout to accommodate Tailscale DERP / cellular wake-ups)
    /// and switches automatically to whichever answers first.
    public func probe(timeout: TimeInterval = 8.0, silent: Bool = false) async {
        guard var cfg = config else { reachability = .checking; latencyMs = nil; return }
        if !silent { reachability = .checking }
        let candidates = cfg.candidateURLs
        let primaryURL = cfg.serverURL
        let outcome = await withTaskGroup(
            of: (URL, Bool, Int?, String?).self,
            returning: (winner: (URL, Int)?, primaryError: String?, anyError: String?).self
        ) { group in
            for server in candidates {
                group.addTask { [transport] in
                    let res = await Self.probeOne(server, transport: transport, timeout: timeout)
                    return (server, res.reachable, res.latencyMs, res.errorReason)
                }
            }
            var primaryErr: String?
            var firstErr: String?
            for await (server, ok, ms, err) in group {
                if ok {
                    group.cancelAll()
                    return ((server, ms ?? 1), nil, nil)
                }
                if server == primaryURL { primaryErr = err }
                if firstErr == nil { firstErr = err }
            }
            return (nil, primaryErr, firstErr)
        }

        if let (winner, ms) = outcome.winner {
            if winner != cfg.serverURL {
                cfg.serverURL = winner
                _ = store.save(cfg)
                config = cfg
                onConfigChanged?(cfg)
            }
            latencyMs = ms
            lastProbedAt = Date()
            reachability = .reachable
            return
        }

        // Fallback for older desktop pairings where Tailscale HTTPS (`https://<name>.ts.net`)
        // was saved even though `tailscale serve` was never enabled (common on Windows):
        // try direct `http://<name>.ts.net:<port>` automatically and persist if reachable.
        let inferred = Self.inferredDirectTailscaleCandidates(for: cfg)
        if !inferred.isEmpty, let (directWinner, ms) = await firstReachableWithLatency(inferred, timeout: timeout) {
            cfg.serverURL = directWinner
            if !cfg.serverURLs.contains(directWinner) {
                cfg.serverURLs.insert(directWinner, at: 0)
            }
            _ = store.save(cfg)
            config = cfg
            onConfigChanged?(cfg)
            latencyMs = ms
            lastProbedAt = Date()
            reachability = .reachable
            return
        }

        latencyMs = nil
        lastProbedAt = Date()
        reachability = .unreachable(outcome.primaryError ?? outcome.anyError ?? "网络不可达")
    }

    /// Derives `http://<host>.ts.net:<port>` fallback URLs when a saved candidate
    /// is portless `https://<host>.ts.net` (which times out if `tailscale serve` is off).
    public nonisolated static func inferredDirectTailscaleCandidates(for cfg: DesktopLinkConfig) -> [URL] {
        let existing = Set(cfg.candidateURLs)
        let preferredPort = cfg.candidateURLs.compactMap(\.port).first(where: { $0 != 443 && $0 != 80 }) ?? 5210
        var out: [URL] = []
        for url in cfg.candidateURLs {
            guard url.scheme?.lowercased() == "https",
                  url.port == nil,
                  let host = url.host?.lowercased(),
                  host.hasSuffix(".ts.net") else { continue }
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "http"
            comps?.port = preferredPort
            if let derived = comps?.url, !existing.contains(derived), !out.contains(derived) {
                out.append(derived)
            }
        }
        return out
    }

    // MARK: Data

    /// Refresh pending requests, tasks, recent sessions, and (when stale or
    /// `force == true`) desktop capabilities. Coalesces concurrent calls so SSE
    /// bursts and foreground transitions never issue overlapping batches.
    public func refresh(force: Bool = false) async {
        guard var cfg = config else { return }
        if cfg.token.isEmpty, let reloaded = store.load(), !reloaded.token.isEmpty {
            cfg = reloaded
            config = reloaded
        }
        guard !cfg.token.isEmpty else {
            reachability = .unreachable("设备已锁定")
            return
        }
        if isRefreshing {
            if force { refreshPendingForce = true }
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }

        var shouldForce = force
        repeat {
            refreshPendingForce = false
            let needCaps = shouldForce || capabilities == nil || capabilitiesFetchedAt.map { Date().timeIntervalSince($0) >= Self.metadataTTL } ?? true
            var finished = false
            for attempt in 0..<2 {
                let current = cfg
                do {
                    async let capsTask: DesktopCapabilities? = needCaps ? (try? fetchCapabilities()) : nil
                    if let dash = try await fetchDashboardIfSupported(current) {
                        if let reqs = dash.requests {
                            requests = reqs
                        } else {
                            requests = try await fetchRequests(current)
                        }
                        if let tks = dash.tasks {
                            tasks = tks
                        } else {
                            tasks = try await fetchTasks(current)
                        }
                        if let running = dash.running {
                            runningAgents = running
                        }
                        if let recent = dash.sessions {
                            sessions = recent
                        } else if let recent = try? await fetchSessions(limit: 50) {
                            sessions = recent
                        }
                        if let curtain = dash.curtain {
                            curtainStatus = curtain
                        } else if let curtain = try? await fetchCurtainStatus() {
                            curtainStatus = curtain
                        }
                    } else {
                        async let r = fetchRequests(current)
                        async let t = fetchTasks(current)
                        async let sessionsTask = try? fetchSessions(limit: 50)
                        async let curtainTask = try? fetchCurtainStatus()
                        requests = try await r
                        tasks = try await t
                        runningAgents = []
                        if let recent = await sessionsTask { sessions = recent }
                        if let curtain = await curtainTask { curtainStatus = curtain }
                    }
                    if needCaps, let caps = await capsTask {
                        capabilities = caps
                        capabilitiesFetchedAt = Date()
                    }
                    lastError = nil
                    lastRefreshedAt = Date()
                    reachability = .reachable
                    finished = true
                    break
                } catch let error as DesktopLinkError {
                    if case .unauthorized = error, !current.token.isEmpty {
                        lastError = error.message
                        unpair()
                        reachability = .unreachable("设备授权已失效")
                        return
                    }
                    if attempt == 0, cfg.candidateURLs.count > 1 {
                        await probe()
                        if let updated = config, updated.serverURL != cfg.serverURL {
                            cfg = updated
                            continue
                        }
                    }
                    lastError = error.message
                    if case .unreachable(let why) = error {
                        reachability = .unreachable(why)
                    } else if case .http(let code, _) = error, (502...504).contains(code) {
                        reachability = .unreachable("网关错误 HTTP \(code)")
                    }
                    finished = true
                    break
                } catch {
                    if attempt == 0, cfg.candidateURLs.count > 1 {
                        await probe()
                        if let updated = config, updated.serverURL != cfg.serverURL {
                            cfg = updated
                            continue
                        }
                    }
                    let reason = Self.describeTransportError(error)
                    lastError = reason
                    reachability = .unreachable(reason)
                    finished = true
                    break
                }
            }
            if !finished { break }
            shouldForce = refreshPendingForce
        } while refreshPendingForce
    }

    private func fetchDashboardIfSupported(_ cfg: DesktopLinkConfig) async throws -> DesktopDashboardResponse? {
        let path = "/api/mobile/dashboard?task_status=all&include_sessions=true&include_curtain=true&session_limit=50"
        let (data, status) = try await transport.send(
            try makeRequest(path: path, method: "GET", body: nil, base: cfg.serverURL, timeout: 15)
        )
        // Older desktop servers (< 0.21.5) lack `/api/mobile/dashboard` and may either
        // return 404 or fall through to the SPA HTML catch-all (`200 OK <!doctype html>`).
        if status == 404 || (status == 200 && Self.looksLikeHTML(data)) { return nil }
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopDashboardResponse.self, from: data)
    }

    /// Fetch the aggregated 0.21.5+ / 0.22.x mobile dashboard in a single roundtrip.
    public func fetchDashboard(
        taskStatus: String = "all",
        includeSessions: Bool = true,
        includeCurtain: Bool = true,
        sessionLimit: Int = 50
    ) async throws -> DesktopDashboardResponse {
        let path = "/api/mobile/dashboard?task_status=\(percentEncode(taskStatus))&include_sessions=\(includeSessions ? "true" : "false")&include_curtain=\(includeCurtain ? "true" : "false")&session_limit=\(max(1, min(200, sessionLimit)))"
        let (data, status) = try await sendWithFailover(path: path, method: "GET", body: nil, timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopDashboardResponse.self, from: data)
    }

    private func fetchRequests(_ cfg: DesktopLinkConfig) async throws -> [DesktopRequest] {
        let (data, status) = try await transport.send(try makeRequest(path: "/api/task-requests?status=pending", method: "GET", body: nil, base: cfg.serverURL))
        guard status == 200 else { throw mapFailure(status, data) }
        struct Wrapper: Codable { let requests: [DesktopRequest] }
        return try decode(Wrapper.self, from: data).requests
    }

    private func fetchTasks(_ cfg: DesktopLinkConfig) async throws -> [DesktopTask] {
        let (data, status) = try await transport.send(try makeRequest(path: "/api/tasks?status=all", method: "GET", body: nil, base: cfg.serverURL))
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopTask].self, from: data)
    }

    /// Approve / reject / answer a pending request. High-risk requests are the
    /// caller's responsibility to confirm twice; the transport layer does not
    /// know about UI. Carries `resource_version` (0.21.6+) for optimistic locking.
    public func decide(_ request: DesktopRequest, decision: Decision, answer: String = "") async throws {
        var payload: [String: String] = ["answer": answer]
        if let version = request.resourceVersion, !version.isEmpty {
            payload["resource_version"] = version
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, status) = try await sendWithFailover(
            path: "/api/task-requests/\(request.requestKey)/\(decision.rawValue)",
            method: "POST",
            body: body
        )
        if status == 409 {
            requests.removeAll { $0.requestKey == request.requestKey }
            throw mapFailure(status, data)
        }
        guard status == 200 else { throw mapFailure(status, data) }
        requests.removeAll { $0.requestKey == request.requestKey }
    }

    public enum Decision: String, Sendable { case approve, reject, answer }

    /// Hand a piece of work to the desktop. Attachments ride as multipart.
    /// Hand work to the desktop. Pass `sessionID` to append to an existing
    /// desktop conversation (one phone chat ↔ one desktop session); omit it to
    /// start a new one.
    public func handOff(
        message: String, title: String = "", attachments: [HandoffAttachment] = [],
        sessionID: String = "", workspace: String = "", agentName: String = "",
        model: String = "", provider: String = "", reasoningEffort: String = ""
    ) async throws -> HandoffResult {
        guard let cfg = config else { throw DesktopLinkError.notPaired }
        let request: URLRequest
        if attachments.isEmpty {
            var object: [String: String] = ["message": message, "title": title]
            if !sessionID.isEmpty { object["session_id"] = sessionID }
            if !workspace.isEmpty { object["workspace"] = workspace }
            if !agentName.isEmpty { object["agent_name"] = agentName }
            if !model.isEmpty { object["model"] = model }
            if !provider.isEmpty { object["provider"] = provider }
            if !reasoningEffort.isEmpty { object["reasoning_effort"] = reasoningEffort }
            let body = try JSONSerialization.data(withJSONObject: object)
            request = try makeRequest(path: "/api/handoff", method: "POST", body: body, base: cfg.serverURL)
        } else {
            let (req, boundary) = try makeUploadRequest(
                path: "/api/handoff", message: message, title: title, files: attachments, base: cfg.serverURL,
                sessionID: sessionID, workspace: workspace, agentName: agentName,
                model: model, provider: provider, reasoningEffort: reasoningEffort
            )
            _ = boundary
            request = req
        }
        let (data, status) = try await transport.send(request)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(HandoffResult.self, from: data)
    }

    public func fetchCapabilities() async throws -> DesktopCapabilities {
        let (data, status) = try await sendWithFailover(path: "/api/mobile/capabilities")
        guard status == 200 else { throw mapFailure(status, data) }
        let decoded = try decode(DesktopCapabilities.self, from: data)
        capabilities = decoded
        capabilitiesFetchedAt = Date()
        return decoded
    }

    public func fetchCurtainStatus() async throws -> DesktopCurtainStatus {
        let (data, status) = try await sendWithFailover(path: "/api/computer/curtain", timeout: 8)
        guard status == 200 else { throw mapFailure(status, data) }
        let decoded = try decode(DesktopCurtainResponse.self, from: data)
        curtainStatus = decoded.curtain
        return decoded.curtain
    }

    @discardableResult
    public func exitCurtain(lockScreen: Bool = true) async throws -> DesktopCurtainExitResponse {
        let body = try JSONSerialization.data(withJSONObject: ["lock_screen": lockScreen])
        let (data, status) = try await sendWithFailover(
            path: "/api/computer/curtain/exit", method: "POST", body: body, timeout: 12
        )
        guard status == 200 else { throw mapFailure(status, data) }
        let decoded = try decode(DesktopCurtainExitResponse.self, from: data)
        if let updated = decoded.curtain {
            curtainStatus = updated
        } else {
            curtainStatus = DesktopCurtainStatus(active: false, trippedReason: lockScreen ? "manual_lock" : "manual_exit")
        }
        return decoded
    }

    public func fetchSessions(limit: Int = 15) async throws -> [DesktopSessionSummary] {
        let (data, status) = try await sendWithFailover(path: "/api/sessions?limit=\(limit)")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopSessionSummary].self, from: data)
    }

    public func taskDetail(id: Int) async throws -> DesktopTaskDetail {
        let (data, status) = try await sendWithFailover(path: "/api/tasks/\(id)/detail")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopTaskDetail.self, from: data)
    }

    @discardableResult
    public func cancelTask(id: Int) async throws -> DesktopTask {
        let (data, status) = try await sendWithFailover(path: "/api/tasks/\(id)/cancel", method: "POST")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopTask.self, from: data)
    }

    @discardableResult
    public func retryTask(id: Int) async throws -> DesktopTask {
        let (data, status) = try await sendWithFailover(path: "/api/tasks/\(id)/retry", method: "POST")
        guard status == 200 else { throw mapFailure(status, data) }
        struct RetryResp: Codable { let task: DesktopTask }
        return try decode(RetryResp.self, from: data).task
    }

    public func uploadFile(
        name: String,
        mimeType: String,
        data: Data
    ) async throws -> UploadedDesktopFile {
        guard let cfg = config else { throw DesktopLinkError.notPaired }
        let boundary = "crab-" + UUID().uuidString
        var request = try makeRequest(path: "/api/files/upload", method: "POST", body: nil, base: cfg.serverURL, timeout: 60)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let safeFilename = name
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFilename.isEmpty ? "attachment" : safeFilename)\"\r\n")
        append("Content-Type: \(mimeType.isEmpty ? "application/octet-stream" : mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        let (respData, status) = try await transport.send(request)
        guard (200...299).contains(status) else { throw mapFailure(status, respData) }
        return try decode(UploadedDesktopFile.self, from: respData)
    }

    public nonisolated static func formatAttachedFilesPrompt(
        message: String,
        files: [UploadedDesktopFile],
        imageCount: Int = 0
    ) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !files.isEmpty else {
            if !trimmed.isEmpty { return trimmed }
            if imageCount > 1 { return "请分析这些图片" }
            if imageCount == 1 { return "请分析这张图片" }
            return ""
        }
        let fileList = files.map { f -> String in
            let kb = max(1, (f.size + 512) / 1024)
            return "- \(f.path) (\(f.file), \(kb)KB)"
        }.joined(separator: "\n")
        let block = "📎 附件：\n\(fileList)\n\n请先读取附件内容，然后根据我的请求处理。"
        return trimmed.isEmpty ? block : "\(trimmed)\n\n\(block)"
    }

    public func sendPrompt(
        sessionID: String,
        message: String,
        images: [String] = [],
        agentName: String? = nil,
        model: String? = nil,
        provider: String? = nil,
        reasoningEffort: String? = nil
    ) async throws {
        guard config != nil else { throw DesktopLinkError.notPaired }
        var payload: [String: Any] = ["message": message, "work_mode": true]
        if !images.isEmpty {
            payload["images"] = images
        }
        if let agentName, !agentName.isEmpty {
            // Backend uses "default" for the main assistant; sending "default"
            // explicitly lets the user switch back from a sub-agent or ACP agent.
            payload["agent"] = (agentName == "main") ? "default" : agentName
        }
        if let model, !model.isEmpty {
            payload["model"] = model
        }
        if let provider, !provider.isEmpty {
            payload["provider"] = provider
        }
        if let reasoningEffort, !reasoningEffort.isEmpty {
            payload["reasoning_effort"] = reasoningEffort
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, status) = try await sendWithFailover(
            path: "/api/sessions/\(sessionID)/prompt",
            method: "POST",
            body: body,
            timeout: images.isEmpty ? 20 : 60
        )
        guard (200...299).contains(status) else { throw mapFailure(status, data) }
    }

    public func abortSession(sessionID: String) async throws {
        let (data, status) = try await sendWithFailover(
            path: "/api/sessions/\(sessionID)/abort", method: "POST"
        )
        guard (200...299).contains(status) else { throw mapFailure(status, data) }
    }

    public func fetchPendingRequests(sessionID: String? = nil) async throws -> [DesktopRequest] {
        var path = "/api/task-requests?status=pending"
        if let sessionID, !sessionID.isEmpty {
            path += "&session_id=" + percentEncode(sessionID)
        }
        let (data, status) = try await sendWithFailover(path: path)
        guard status == 200 else { throw mapFailure(status, data) }
        struct Wrapper: Codable { let requests: [DesktopRequest] }
        return try decode(Wrapper.self, from: data).requests
    }

    public func listProviders(force: Bool = false) async throws -> [DesktopProviderInfo] {
        if !force, !cachedProviders.isEmpty,
           let fetchedAt = providersFetchedAt,
           Date().timeIntervalSince(fetchedAt) < Self.metadataTTL {
            return cachedProviders
        }
        let (data, status) = try await sendWithFailover(path: "/api/providers")
        guard status == 200 else { throw mapFailure(status, data) }
        let decoded = try decode([DesktopProviderInfo].self, from: data)
        cachedProviders = decoded
        providersFetchedAt = Date()
        return decoded
    }

    public func listProviderModels(providerName: String) async throws -> [DesktopModelEntry] {
        let path = "/api/providers/\(percentEncode(providerName))/models"
        let (data, status) = try await sendWithFailover(path: path, timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopModelEntry].self, from: data)
    }

    public func fetchACPModels(agent: String, force: Bool = false) async throws -> DesktopACPModels {
        if !force, let entry = acpModelsCache[agent],
           Date().timeIntervalSince(entry.fetchedAt) < Self.metadataTTL {
            return entry.models
        }
        let path = "/api/agents/acp/models?agent=" + percentEncode(agent)
        let (data, status) = try await sendWithFailover(path: path, timeout: 25)
        guard status == 200 else { throw mapFailure(status, data) }
        let decoded = try decode(DesktopACPModels.self, from: data)
        acpModelsCache[agent] = (decoded, Date())
        return decoded
    }

    public func officePreviewHTML(path: String) async throws -> String {
        let route = "/api/documents/preview?path=" + percentEncode(path)
        let (data, status) = try await sendWithFailover(path: route)
        guard status == 200 else { throw mapFailure(status, data) }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let html = json["html"] as? String {
            return html
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func webSearch(query: String, limit: Int = 6) async throws -> [DesktopWebSearchHit] {
        guard let cfg = config else { throw DesktopLinkError.notPaired }
        let body = try JSONSerialization.data(withJSONObject: ["query": query, "limit": limit])
        let (data, status) = try await transport.send(
            try makeRequest(path: "/api/mobile/web-search", method: "POST", body: body, base: cfg.serverURL, timeout: 12)
        )
        guard status == 200 else { throw mapFailure(status, data) }
        struct Resp: Codable { let results: [DesktopWebSearchHit] }
        return try decode(Resp.self, from: data).results
    }

    public func webFetch(url: URL, maxChars: Int = 10_000) async throws -> WebPage {
        guard let cfg = config else { throw DesktopLinkError.notPaired }
        let body = try JSONSerialization.data(withJSONObject: ["url": url.absoluteString, "max_length": maxChars])
        let (data, status) = try await transport.send(
            try makeRequest(path: "/api/mobile/web-fetch", method: "POST", body: body, base: cfg.serverURL, timeout: 15)
        )
        guard status == 200 else { throw mapFailure(status, data) }
        struct Resp: Codable { let title: String; let url: String; let text: String }
        let decoded = try decode(Resp.self, from: data)
        return WebPage(title: decoded.title, text: decoded.text, url: decoded.url)
    }

    /// Subscribe to real-time SSE events for one desktop session (or global when `sessionID == nil`).
    public func eventStream(sessionID: String? = nil) -> AsyncThrowingStream<DesktopSSEEvent, any Error>? {
        guard let cfg = config else { return nil }
        return DesktopEventStream().subscribe(serverURL: cfg.serverURL, token: cfg.token, sessionID: sessionID)
    }

    /// Re-read one task so a detail view shows the latest status/summary.
    public func task(id: Int) async throws -> DesktopTask {
        let (data, status) = try await sendWithFailover(path: "/api/tasks/\(id)")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopTask.self, from: data)
    }

    /// Artifacts produced for a task (latest versions).
    public func artifacts(taskID: Int) async throws -> [DesktopArtifact] {
        let (data, status) = try await sendWithFailover(path: "/api/tasks/\(taskID)/artifacts")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopArtifact].self, from: data)
    }

    /// Download an artifact's bytes so the user can export it.
    public func download(artifact: DesktopArtifact) async throws -> Data {
        let path = "/api/documents/download?path=" + percentEncode(artifact.path)
        let (data, status) = try await sendWithFailover(path: path, timeout: 60)
        guard status == 200 else { throw mapFailure(status, data) }
        return data
    }

    /// Poll a desktop task until it leaves the open states, then return it.
    /// Bounded so a stuck desktop never hangs the phone's turn.
    public func waitForTask(_ taskID: Int, timeout: TimeInterval = 90) async throws -> DesktopTask {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let task = try await self.task(id: taskID)
            if !task.isOpen { return task }
            if Date() >= deadline { return task }
            try await _Concurrency.Task.sleep(for: .seconds(2))
        }
    }

    /// The desktop conversation's messages, newest last. This is how the
    /// phone shows what the desktop agent actually replied.
    public func messages(sessionID: String) async throws -> [DesktopMessage] {
        let (data, status) = try await sendWithFailover(path: "/api/sessions/\(sessionID)/messages")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopMessage].self, from: data)
    }

    /// Paginated history matching the desktop web UI (`/message-page`).
    /// Cursors are exclusive `sequence:id` pairs (`before` for older pages,
    /// `after` for forward tail catch-up).
    public func messagePage(
        sessionID: String,
        limit: Int = 100,
        before: String? = nil,
        after: String? = nil,
        branch: String? = nil
    ) async throws -> DesktopMessagePage {
        let clamped = max(1, min(100, limit))
        var query = ["limit=\(clamped)"]
        if let branch, !branch.isEmpty {
            query.append("branch=" + percentEncode(branch))
        }
        if let before, !before.isEmpty {
            query.append("before=" + percentEncode(before))
        } else if let after, !after.isEmpty {
            query.append("after=" + percentEncode(after))
        }
        let path = "/api/sessions/\(percentEncode(sessionID))/message-page?" + query.joined(separator: "&")
        let (data, status) = try await sendWithFailover(path: path)
        if status == 200, Self.looksLikeHTML(data) {
            throw DesktopLinkError.http(404, "Mac 端版本较旧，未支持分页接口")
        }
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMessagePage.self, from: data)
    }

    /// Lazily fetch base64 data URLs for a multimodal message (`has_images == true`).
    public func messageImages(sessionID: String, messageID: Int) async throws -> [String] {
        let (data, status) = try await sendWithFailover(
            path: "/api/sessions/\(sessionID)/messages/\(messageID)/images",
            timeout: 30
        )
        guard status == 200 else { throw mapFailure(status, data) }
        struct Resp: Codable { let images: [String] }
        return try decode(Resp.self, from: data).images
    }

    /// Executes an authenticated request against the active server URL,
    /// automatically failing over to an alternate saved address (Tailscale ↔ LAN)
    /// when a transport/network error occurs. Never retries HTTP 4xx/5xx server
    /// responses so non-idempotent POSTs that reached the server are never duplicated.
    /// Fetch raw bytes from an authorized desktop `/api/...` relative path
    /// (e.g., workspace images rendered inside Markdown bubbles).
    public func fetchRawData(path: String, timeout: TimeInterval = 30) async throws -> Data {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/api/") else { throw DesktopLinkError.invalidResponse }
        let (data, status) = try await sendGETWithFailover(path: trimmed, timeout: timeout)
        guard status == 200 else { throw mapFailure(status, data) }
        return data
    }

    func sendWithFailover(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) async throws -> (Data, Int) {
        guard var cfg = config else { throw DesktopLinkError.notPaired }
        if cfg.candidateURLs.count > 1, reachability != .reachable {
            await probe()
            if let updated = config { cfg = updated }
        }
        for attempt in 0..<2 {
            do {
                let result = try await transport.send(try makeRequest(
                    path: path, method: method, body: body, base: cfg.serverURL, timeout: timeout
                ))
                if result.1 == 401, !cfg.token.isEmpty {
                    lastError = DesktopLinkError.unauthorized.message
                    unpair()
                    reachability = .unreachable("设备授权已失效")
                    return result
                }
                if result.1 > 0 {
                    reachability = .reachable
                }
                return result
            } catch {
                if attempt == 0, cfg.candidateURLs.count > 1 {
                    let prevURL = cfg.serverURL
                    await probe()
                    if let updated = config, updated.serverURL != prevURL {
                        cfg = updated
                        continue
                    }
                }
                throw error
            }
        }
        throw DesktopLinkError.unreachable("网络不可达")
    }

    func sendGETWithFailover(
        path: String, timeout: TimeInterval = 20
    ) async throws -> (Data, Int) {
        try await sendWithFailover(path: path, method: "GET", body: nil, timeout: timeout)
    }

    /// Lightweight conversation outline (`GET /api/sessions/{id}/outline`, 0.22.3).
    /// Returns an empty list on older desktop servers that return 404.
    public func sessionOutline(
        sessionID: String,
        since: Int? = nil,
        branch: String? = nil
    ) async throws -> [DesktopOutlinePoint] {
        var query: [String] = []
        if let since { query.append("since=\(since)") }
        if let branch, !branch.isEmpty { query.append("branch=" + percentEncode(branch)) }
        let suffix = query.isEmpty ? "" : "?" + query.joined(separator: "&")
        let path = "/api/sessions/\(percentEncode(sessionID))/outline" + suffix
        let (data, status) = try await sendWithFailover(path: path, method: "GET", body: nil, timeout: 15)
        if status == 404 || (status == 200 && Self.looksLikeHTML(data)) { return [] }
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopOutlinePoint].self, from: data)
    }

    /// Read desktop push notification status & masked config (`GET /api/push/status`).
    public func fetchPushStatus() async throws -> DesktopPushStatus {
        let (data, status) = try await sendWithFailover(path: "/api/push/status", method: "GET", body: nil, timeout: 12)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopPushStatus.self, from: data)
    }

    /// Update desktop push notification config (`PUT /api/push/config`) and return fresh status.
    @discardableResult
    public func updatePushConfig(_ update: DesktopPushConfigUpdate) async throws -> DesktopPushStatus {
        let body = try JSONEncoder().encode(update)
        let (data, status) = try await sendWithFailover(path: "/api/push/config", method: "PUT", body: body, timeout: 12)
        guard status == 200 else { throw mapFailure(status, data) }
        return try await fetchPushStatus()
    }

    /// Trigger a test push notification from the desktop (`POST /api/push/test`).
    @discardableResult
    public func sendPushTest(
        title: String = "🔔 CrabAgent 推送测试",
        body messageBody: String = "如果你看到这条通知，说明手机与 Mac 推送通道已打通。"
    ) async throws -> Bool {
        let body = try JSONSerialization.data(withJSONObject: ["title": title, "body": messageBody])
        let (data, status) = try await sendWithFailover(path: "/api/push/test", method: "POST", body: body, timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        struct Resp: Codable { let success: Bool }
        return try decode(Resp.self, from: data).success
    }

    /// Batch-fetch normalized quota & balance cards for all enabled desktop providers (`GET /api/providers/quotas`).
    public func fetchProviderQuotas(includeACP: Bool = true) async throws -> DesktopQuotasResponse {
        let path = "/api/providers/quotas?include_acp=\(includeACP ? "true" : "false")"
        let (data, status) = try await sendWithFailover(path: path, method: "GET", body: nil, timeout: 25)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopQuotasResponse.self, from: data)
    }

    /// Fetch normalized quota/balance card for one named desktop provider (`GET /api/providers/quota`).
    public func fetchProviderQuota(name: String) async throws -> DesktopProviderQuota {
        let path = "/api/providers/quota?name=" + percentEncode(name)
        let (data, status) = try await sendWithFailover(path: path, method: "GET", body: nil, timeout: 20)
        guard status == 200 else { throw mapFailure(status, data) }
        struct Wrapper: Codable { let normalized: DesktopProviderQuota? }
        guard let normalized = try decode(Wrapper.self, from: data).normalized else {
            throw DesktopLinkError.invalidResponse
        }
        return normalized
    }

    public func listSkills() async throws -> [DesktopSkillSummary] {
        let (data, status) = try await sendGETWithFailover(path: "/api/settings/skills")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopSkillSummary].self, from: data)
    }

    public func skillDetail(name: String) async throws -> DesktopSkillDetail {
        let (data, status) = try await sendGETWithFailover(path: "/api/settings/skills/\(percentEncode(name))")
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopSkillDetail.self, from: data)
    }

    /// Downloads a skill's whole directory (SKILL.md, scripts, references, config)
    /// as an uncompressed tar archive, excluding logs and caches.
    public func skillBundle(name: String) async throws -> Data {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/settings/skills/\(percentEncode(name))/bundle", timeout: 60
        )
        guard status == 200 else { throw mapFailure(status, data) }
        // Older desktop builds without `/bundle` fall through to the SPA HTML
        // catch-all (`200 OK`, `<!doctype html>...`). Reject that clearly.
        if let head = String(data: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           head.hasPrefix("<!doctype html") || head.hasPrefix("<html") {
            throw DesktopLinkError.http(404, "Mac 端版本较旧，尚未支持技能脚本包下载，请重启或更新 Mac 端服务")
        }
        return data
    }

    public func sendRaw(_ request: URLRequest) async throws -> (Data, Int) {
        try await transport.send(request)
    }

    // MARK: Request building

    func makeRequest(
        path: String, method: String, body: Data?, base: URL, auth: Bool = true, timeout: TimeInterval = 20
    ) throws -> URLRequest {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw DesktopLinkError.invalidResponse }
        // The server may be configured with or without a trailing path; the API is always at /api.
        let prefix = Self.normalizedBasePath(components.path)
        // `path` may carry a query string ("/api/x?status=pending"); keep it out of
        // the path component or URLComponents will percent-encode the "?".
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        components.path = prefix + parts[0]
        components.percentEncodedQuery = parts.count > 1 ? String(parts[1]) : nil
        guard let url = components.url else { throw DesktopLinkError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if auth {
            if let current = config, current.token.isEmpty, let reloaded = store.load(), !reloaded.token.isEmpty {
                config = reloaded
            }
            guard let token = config?.token, !token.isEmpty else {
                throw DesktopLinkError.unreachable("设备已锁定，请解锁后重试")
            }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func makeUploadRequest(
        path: String, message: String, title: String, files: [HandoffAttachment], base: URL,
        sessionID: String = "", workspace: String = "", agentName: String = "",
        model: String = "", provider: String = "", reasoningEffort: String = ""
    ) throws -> (URLRequest, String) {
        let boundary = "crab-" + UUID().uuidString
        var request = try makeRequest(path: path, method: "POST", body: nil, base: base)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"message\"\r\n\r\n\(message)\r\n")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"title\"\r\n\r\n\(title)\r\n")
        if !sessionID.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"session_id\"\r\n\r\n\(sessionID)\r\n")
        }
        if !workspace.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"workspace\"\r\n\r\n\(workspace)\r\n")
        }
        if !agentName.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"agent_name\"\r\n\r\n\(agentName)\r\n")
        }
        if !model.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"model\"\r\n\r\n\(model)\r\n")
        }
        if !provider.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"provider\"\r\n\r\n\(provider)\r\n")
        }
        if !reasoningEffort.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"reasoning_effort\"\r\n\r\n\(reasoningEffort)\r\n")
        }
        for file in files {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"files\"; filename=\"\(file.name)\"\r\n")
            append("Content-Type: \(file.mimeType)\r\n\r\n")
            body.append(file.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")
        request.httpBody = body
        return (request, boundary)
    }

    func percentEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw DesktopLinkError.invalidResponse }
    }

    func mapFailure(_ status: Int, _ data: Data) -> DesktopLinkError {
        if status == 401 { return .unauthorized }
        struct Detail: Codable { let detail: String }
        let detail = (try? JSONDecoder().decode(Detail.self, from: data))?.detail
            ?? String(data: data.prefix(200), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if status == 409 { return .conflict(detail) }
        if status == 0 { return .unreachable("无响应") }
        return .http(status, detail)
    }
}

public struct HandoffAttachment: Sendable {
    public let name: String
    public let mimeType: String
    public let data: Data
    public init(name: String, mimeType: String, data: Data) { self.name = name; self.mimeType = mimeType; self.data = data }
}

// MARK: - Storage

public protocol DesktopLinkStore: Sendable {
    func load() -> DesktopLinkConfig?
    func save(_ config: DesktopLinkConfig) -> Bool
    func clear() -> Bool
}

/// Stores the device token in the Keychain (the secret) and the rest in
/// `UserDefaults` (non-secret). Falls back to memory when the Keychain is
/// unavailable so unsigned simulator builds still work for UI testing.
public final class KeychainDesktopLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let service: String
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var fallbackToken: String?

    public init(service: String = "com.crabagent.ios.desktop-link", defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
    }

    public func load() -> DesktopLinkConfig? {
        guard let data = defaults.data(forKey: service + ".cfg"),
              var cfg = try? JSONDecoder().decode(DesktopLinkConfig.self, from: data) else { return nil }
        if let token = readToken() { cfg.token = token }
        return cfg
    }

    public func save(_ config: DesktopLinkConfig) -> Bool {
        var toStore = config
        toStore.token = "" // never persist the secret in UserDefaults
        guard let data = try? JSONEncoder().encode(toStore) else { return false }
        defaults.set(data, forKey: service + ".cfg")
        return writeToken(config.token)
    }

    public func clear() -> Bool {
        defaults.removeObject(forKey: service + ".cfg")
        lock.lock(); fallbackToken = nil; lock.unlock()
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }

    private func readToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            // Migrate existing items from WhenUnlocked to AfterFirstUnlock in-place.
            let target: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            let attrs: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            SecItemUpdate(target as CFDictionary, attrs as CFDictionary)
            return String(data: data, encoding: .utf8)
        }
        lock.lock(); defer { lock.unlock() }
        return fallbackToken
    }

    private func writeToken(_ token: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return true }
        // Unsigned simulator build: keep it for this process only.
        lock.lock(); fallbackToken = token; lock.unlock()
        return true
    }
}


/// In-memory store for unit tests.
public final class InMemoryDesktopLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let lock = NSLock()
    private var cfg: DesktopLinkConfig?
    public init() {}
    public func load() -> DesktopLinkConfig? { lock.lock(); defer { lock.unlock() }; return cfg }
    public func save(_ config: DesktopLinkConfig) -> Bool { lock.lock(); cfg = config; lock.unlock(); return true }
    public func clear() -> Bool { lock.lock(); cfg = nil; lock.unlock(); return true }
}

/// ``UserDefaults``-backed store for UI tests and unsigned simulator builds,
/// where the Keychain has no entitlement. The token lives in the defaults
/// suite of the *test* app only — never used in release builds.
public final class DefaultsDesktopLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let key: String
    private let defaults: UserDefaults
    public init(defaults: UserDefaults, key: String = "com.crabagent.ios.desktop-link.ui") {
        self.defaults = defaults
        self.key = key
    }
    public func load() -> DesktopLinkConfig? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(DesktopLinkConfig.self, from: data)
    }
    public func save(_ config: DesktopLinkConfig) -> Bool {
        guard let data = try? JSONEncoder().encode(config) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
    public func clear() -> Bool { defaults.removeObject(forKey: key); return true }
}
