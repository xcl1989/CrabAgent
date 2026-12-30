import Foundation

/// Connection to the desktop CrabAgent over the user's own tailnet (roadmap F1).
///
/// The desktop is the executor; the phone follows and decides. Nothing here
/// runs an agent — every call maps onto an existing desktop endpoint.
/// Reachability is *probed*, never assumed: the Mac may be asleep or off the
/// tailnet, and the UI must say so instead of failing silently.
public struct DesktopLinkConfig: Codable, Equatable, Sendable {
    public var serverURL: URL
    /// All known addresses for this desktop (e.g. Tailscale HTTPS + LAN HTTP).
    /// Stored so `probe()` can automatically fail over when switching networks.
    public var serverURLs: [URL]
    public var token: String
    public var deviceID: Int
    public var deviceName: String
    public var defaultWorkspace: String

    public init(
        serverURL: URL,
        serverURLs: [URL] = [],
        token: String,
        deviceID: Int,
        deviceName: String,
        defaultWorkspace: String
    ) {
        self.serverURL = serverURL
        var merged = [serverURL]
        for url in serverURLs where !merged.contains(url) { merged.append(url) }
        self.serverURLs = merged
        self.token = token
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.defaultWorkspace = defaultWorkspace
    }

    public var candidateURLs: [URL] {
        var out = [serverURL]
        for url in serverURLs where !out.contains(url) { out.append(url) }
        return out
    }

    enum CodingKeys: String, CodingKey {
        case serverURL, serverURLs, token, deviceID, deviceName, defaultWorkspace
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = try c.decode(URL.self, forKey: .serverURL)
        let extras = try c.decodeIfPresent([URL].self, forKey: .serverURLs) ?? []
        let token = try c.decode(String.self, forKey: .token)
        let deviceID = try c.decode(Int.self, forKey: .deviceID)
        let deviceName = try c.decode(String.self, forKey: .deviceName)
        let defaultWorkspace = try c.decode(String.self, forKey: .defaultWorkspace)
        self.init(
            serverURL: primary,
            serverURLs: extras,
            token: token,
            deviceID: deviceID,
            deviceName: deviceName,
            defaultWorkspace: defaultWorkspace
        )
    }
}

public enum DesktopLinkError: Error, Equatable {
    case notPaired
    case unreachable(String)
    case unauthorized
    case conflict(String)
    case http(Int, String)
    case invalidResponse
    case badQR
    case serverRequired

    /// Short, user-facing Chinese message. Never leaks tokens or paths.
    public var message: String {
        switch self {
        case .notPaired: return "还没有连接桌面。"
        case .unreachable(let why): return "连不上桌面：\(why)。请确认电脑已开机，且手机在同一 Wi-Fi 或已连 Tailscale。"
        case .unauthorized: return "桌面拒绝了这次请求，请重新配对。"
        case .conflict(let detail): return detail.isEmpty ? "该请求已变更或已被其他设备处理，请刷新查看。" : detail
        case .http(let code, let detail): return "桌面返回错误 \(code)\(detail.isEmpty ? "" : "：" + detail)"
        case .invalidResponse: return "桌面的响应无法识别。"
        case .badQR: return "这个二维码不是 CrabAgent 配对码。"
        case .serverRequired: return "二维码里没有桌面地址，请先在桌面设置服务器地址。"
        }
    }
}

public enum Reachability: Equatable, Sendable {
    case checking, reachable, unreachable(String)
}

// MARK: - Wire models (only the fields the phone shows or sends)

/// Snapshot returned by `GET /api/computer/curtain` for macOS Privacy Curtain status.
public struct DesktopCurtainStatus: Codable, Equatable, Sendable {
    public let active: Bool
    public let startedAt: Int64?
    public let expiresAt: Int64?
    public let remainingSeconds: Int
    public let trippedReason: String

    enum CodingKeys: String, CodingKey {
        case active, startedAt, expiresAt, remainingSeconds, trippedReason
    }

    public init(
        active: Bool = false,
        startedAt: Int64? = nil,
        expiresAt: Int64? = nil,
        remainingSeconds: Int = 0,
        trippedReason: String = ""
    ) {
        self.active = active
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.remainingSeconds = remainingSeconds
        self.trippedReason = trippedReason
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        self.startedAt = try c.decodeIfPresent(Int64.self, forKey: .startedAt)
        self.expiresAt = try c.decodeIfPresent(Int64.self, forKey: .expiresAt)
        self.remainingSeconds = try c.decodeIfPresent(Int.self, forKey: .remainingSeconds) ?? 0
        self.trippedReason = try c.decodeIfPresent(String.self, forKey: .trippedReason) ?? ""
    }
}

public struct DesktopCurtainResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let supported: Bool?
    public let curtain: DesktopCurtainStatus
}

public struct DesktopCurtainExitResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let wasActive: Bool?
    public let locked: Bool?
    public let curtain: DesktopCurtainStatus?
}

public struct DesktopTask: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let status: String
    public let workspace: String?
    public let resultSummary: String?
    public let warningSummary: String?
    public let source: String?
    public let sourceSession: String?
    public let ownerName: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, status, workspace, source
        case resultSummary = "result_summary"
        case warningSummary = "warning_summary"
        case sourceSession = "source_session"
        case ownerName = "owner_name"
        case updatedAt = "updated_at"
    }

    /// Status bucket the phone UI groups by. Mirrors the desktop's open/done split.
    public var isOpen: Bool { ["pending", "in_progress", "waiting_user"].contains(status) }
    /// Tasks actively running or waiting for user input on the desktop (excludes
    /// passive `pending` items such as email-extracted reminders).
    public var isActive: Bool { ["in_progress", "waiting_user"].contains(status) }
    public var label: String {
        switch status {
        case "pending": return "待处理"
        case "in_progress": return "进行中"
        case "waiting_user": return "等你处理"
        case "done": return "完成"
        case "partial": return "部分完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        default: return status
        }
    }
}

public struct DesktopArtifact: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let path: String
    public let status: String
    public let version: Int?
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, path, status, version
        case createdAt = "created_at"
    }

    public var fileName: String { (path as NSString).lastPathComponent }
    public var isAvailable: Bool { status == "available" }
}

public struct DesktopRequestDetail: Equatable, Sendable {
    public struct Field: Equatable, Sendable, Identifiable {
        public var id: String { label + ":" + value }
        public let label: String
        public let value: String
        public let isMonospaced: Bool
        public init(label: String, value: String, isMonospaced: Bool = false) {
            self.label = label
            self.value = value
            self.isMonospaced = isMonospaced
        }
    }

    /// Human-friendly headline replacing raw tool names like `antigravity_delegate`.
    public let actionHeadline: String
    /// Short operation badge such as "执行命令", "编辑文件", or tool name.
    public let actionBadge: String?
    /// Primary code / command / summary block to display prominently.
    public let codePreview: String?
    /// Target file path when present.
    public let targetPath: String?
    /// Additional structured parameters for inspection.
    public let fields: [Field]
}

public struct DesktopRequest: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let requestKey: String
    public let taskID: Int?
    public let sessionID: String?
    public let requestType: String
    public let operation: String?
    public let title: String
    public let question: String?
    public let options: [DesktopChoice]?
    public let riskLevel: String
    public let description: String?
    public let argsSummary: String?
    public let argsFields: [String: String]
    public let originDisplayName: String?
    public let resourceVersion: String?
    public let status: String?
    public let expiresAt: String?
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, question, options, description, operation, status
        case requestKey = "request_key"
        case taskID = "task_id"
        case sessionID = "session_id"
        case requestType = "request_type"
        case riskLevel = "risk_level"
        case displayPayload = "display_payload"
        case resourceVersion = "resource_version"
        case expiresAt = "expires_at"
        case createdAt = "created_at"
    }

    public struct DesktopChoice: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    private struct RawDisplayPayload: Decodable {
        let argsSummary: String?
        let argsDetail: String?
        let args: [String: AnyStringValue]?
        let origin: RawOrigin?

        enum CodingKeys: String, CodingKey {
            case args, origin
            case argsSummary = "args_summary"
            case argsDetail = "args_detail"
        }
    }

    private struct RawOrigin: Decodable {
        let agentName: String?
        let displayName: String?

        enum CodingKeys: String, CodingKey {
            case agentName = "agent_name"
            case displayName = "display_name"
        }
    }

    /// Decodes heterogeneous JSON values (string / number / bool / nested JSON) into strings.
    private struct AnyStringValue: Decodable {
        let stringValue: String
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { stringValue = s; return }
            if let b = try? c.decode(Bool.self) { stringValue = b ? "true" : "false"; return }
            if let i = try? c.decode(Int.self) { stringValue = String(i); return }
            if let d = try? c.decode(Double.self) { stringValue = String(d); return }
            if let arr = try? c.decode([AnyStringValue].self) {
                stringValue = arr.map(\.stringValue).joined(separator: ", ")
                return
            }
            if let dict = try? c.decode([String: AnyStringValue].self) {
                let pairs = dict.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value.stringValue)" }
                stringValue = pairs.joined(separator: "\n")
                return
            }
            stringValue = ""
        }
    }

    public var isHighRisk: Bool { riskLevel == "high" || riskLevel == "critical" }
    public var riskLabel: String {
        switch riskLevel {
        case "critical": return "极高风险"
        case "high": return "高风险"
        case "medium": return "中风险"
        default: return "低风险"
        }
    }
    public var kindLabel: String {
        switch requestType {
        case "approval": return "需要批准"
        case "choice": return "需要选择"
        case "input": return "需要回答"
        case "human_step": return "需要你操作"
        case "review": return "需要确认结果"
        default: return "需要处理"
        }
    }

    public var toolName: String? {
        guard let op = operation, !op.isEmpty else { return nil }
        if op.hasPrefix("tool:") { return String(op.dropFirst(5)) }
        return op
    }

    public var expiresDate: Date? {
        guard let raw = expiresAt, !raw.isEmpty else { return nil }
        return Self.parseServerDate(raw)
    }

    /// Structured, human-readable breakdown of the approval payload (works with
    /// both new servers returning `display_payload.args` and older servers that
    /// only send a JSON string inside `display_payload.args_summary`).
    public var parsedDetail: DesktopRequestDetail {
        var merged = argsFields
        if merged.isEmpty, let raw = argsSummary,
           let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in obj {
                if let s = v as? String {
                    merged[k] = s
                } else if let n = v as? NSNumber {
                    merged[k] = n.stringValue
                } else if let nested = try? JSONSerialization.data(withJSONObject: v),
                          let str = String(data: nested, encoding: .utf8) {
                    merged[k] = str
                }
            }
        }

        let tool = toolName ?? ""
        let kind = (merged["kind"] ?? "").lowercased()
        let path = merged["path"] ?? merged["file_path"] ?? merged["TargetFile"] ?? merged["AbsolutePath"]
        let command = merged["command"] ?? merged["CommandLine"] ?? merged["cmd"]
        let summary = merged["summary"]

        var actionBadge: String? = tool.isEmpty ? nil : tool
        var headline = title

        if tool == "antigravity_delegate" || title.contains("antigravity_delegate") {
            let kindText: String
            switch kind {
            case "execute": kindText = "执行终端命令"
            case "edit": kindText = "编辑文件"
            case "delete": kindText = "删除文件"
            case "write": kindText = "写入文件"
            default: kindText = kind.isEmpty ? "外部 Agent 操作" : "执行 \(kind)"
            }
            actionBadge = "Antigravity · \(kindText)"
            headline = kindText
        } else if tool == "bash" || tool == "shell" || tool == "run_command" {
            actionBadge = "终端命令"
            headline = "执行终端命令"
        } else if ["write", "write_file", "edit", "edit_file"].contains(tool) {
            actionBadge = "文件修改"
            headline = tool.contains("write") ? "写入文件" : "编辑文件"
        } else if tool == "workbench_bash_source" {
            actionBadge = "工作台脚本"
            headline = "审核工作台 Bash 脚本"
        } else if tool.hasPrefix("macos_") || tool.hasPrefix("computer_") {
            actionBadge = "桌面控制 · \(tool)"
        }

        // Choose the most informative primary preview.
        let scriptText = merged["script"] ?? merged["bash_script"]
        let primaryPreview: String?
        if let scriptText, !scriptText.isEmpty, tool == "workbench_bash_source" {
            primaryPreview = scriptText
        } else if let command, !command.isEmpty {
            primaryPreview = command
        } else if let summary, !summary.isEmpty {
            primaryPreview = summary
        } else if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            primaryPreview = description
        } else if let argsSummary, !argsSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  argsSummary != "{}" {
            primaryPreview = argsSummary
        } else {
            primaryPreview = nil
        }

        let skipKeys: Set<String> = [
            "kind", "summary", "command", "CommandLine", "cmd",
            "path", "file_path", "TargetFile", "AbsolutePath", "tool_call_id"
        ]
        var fields: [DesktopRequestDetail.Field] = []
        if let summary, !summary.isEmpty, primaryPreview != summary {
            fields.append(.init(label: "摘要", value: summary, isMonospaced: false))
        }
        for key in merged.keys.sorted() where !skipKeys.contains(key) {
            let val = merged[key] ?? ""
            guard !val.isEmpty else { continue }
            fields.append(.init(label: key, value: val, isMonospaced: val.contains("/") || val.contains("{")))
        }

        return DesktopRequestDetail(
            actionHeadline: headline,
            actionBadge: actionBadge,
            codePreview: primaryPreview,
            targetPath: path,
            fields: fields
        )
    }

    private static func parseServerDate(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        // Python's datetime.now().isoformat() emits local wall-clock time without a timezone suffix.
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            df.dateFormat = fmt
            if let d = df.date(from: raw) { return d }
        }
        return nil
    }

    /// Choices may arrive as `[{"id","label"}]` or `["A", "B"]`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        requestKey = try c.decode(String.self, forKey: .requestKey)
        taskID = try c.decodeIfPresent(Int.self, forKey: .taskID)
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        requestType = try c.decode(String.self, forKey: .requestType)
        operation = try c.decodeIfPresent(String.self, forKey: .operation)
        title = try c.decode(String.self, forKey: .title)
        question = try c.decodeIfPresent(String.self, forKey: .question)
        riskLevel = try c.decodeIfPresent(String.self, forKey: .riskLevel) ?? "low"
        description = try c.decodeIfPresent(String.self, forKey: .description)
        resourceVersion = try c.decodeIfPresent(String.self, forKey: .resourceVersion)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)

        if let payload = try? c.decodeIfPresent(RawDisplayPayload.self, forKey: .displayPayload) {
            argsSummary = payload.argsDetail ?? payload.argsSummary
            var map: [String: String] = [:]
            if let rawArgs = payload.args {
                for (k, v) in rawArgs where !v.stringValue.isEmpty {
                    map[k] = v.stringValue
                }
            }
            argsFields = map
            originDisplayName = payload.origin?.displayName ?? payload.origin?.agentName
        } else {
            argsSummary = nil
            argsFields = [:]
            originDisplayName = nil
        }

        if c.contains(.options) {
            // Choices arrive as [{"id","label"}] or ["A","B"]; accept both.
            if let objects = try? c.decode([DesktopChoice].self, forKey: .options) {
                options = objects
            } else if let strings = try? c.decode([String].self, forKey: .options) {
                options = strings.map { DesktopChoice(id: $0, label: $0) }
            } else {
                options = nil
            }
        } else {
            options = nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(requestKey, forKey: .requestKey)
        try c.encodeIfPresent(taskID, forKey: .taskID)
        try c.encodeIfPresent(sessionID, forKey: .sessionID)
        try c.encode(requestType, forKey: .requestType)
        try c.encodeIfPresent(operation, forKey: .operation)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(question, forKey: .question)
        try c.encodeIfPresent(options, forKey: .options)
        try c.encode(riskLevel, forKey: .riskLevel)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(resourceVersion, forKey: .resourceVersion)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
    }
}

public struct DesktopAgentCapability: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let icon: String
    public let runtime: String
    public let enabled: Bool
    public let availability: String?

    enum CodingKeys: String, CodingKey {
        case name, icon, runtime, enabled, availability
        case displayName = "display_name"
    }

    public var isReady: Bool {
        enabled && (availability == nil || availability == "ready")
    }

    public init(
        name: String,
        displayName: String,
        icon: String,
        runtime: String,
        enabled: Bool,
        availability: String? = nil
    ) {
        self.name = name
        self.displayName = displayName
        self.icon = icon
        self.runtime = runtime
        self.enabled = enabled
        self.availability = availability
    }
}

public struct DesktopFeatures: Codable, Equatable, Sendable {
    public let searxng: Bool
    public let webSearch: Bool
    public let officecli: Bool

    enum CodingKeys: String, CodingKey {
        case searxng
        case webSearch = "web_search"
        case officecli
    }

    public init(searxng: Bool = false, webSearch: Bool = false, officecli: Bool = false) {
        self.searxng = searxng
        self.webSearch = webSearch || searxng
        self.officecli = officecli
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let searxng = try c.decodeIfPresent(Bool.self, forKey: .searxng) ?? false
        let webSearch = try c.decodeIfPresent(Bool.self, forKey: .webSearch) ?? searxng
        let officecli = try c.decodeIfPresent(Bool.self, forKey: .officecli) ?? false
        self.searxng = searxng
        self.webSearch = webSearch
        self.officecli = officecli
    }
}

public struct DesktopCapabilities: Codable, Equatable, Sendable {
    public let defaultWorkspace: String
    public let recentWorkspaces: [String]
    public let agents: [DesktopAgentCapability]
    public let features: DesktopFeatures

    enum CodingKeys: String, CodingKey {
        case agents, features
        case defaultWorkspace = "default_workspace"
        case recentWorkspaces = "recent_workspaces"
    }
}

public struct DesktopRunInfo: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let status: String
    public let agentName: String?
    public let summary: String?
    public let startedAt: String?
    public let endedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, status, summary
        case agentName = "agent_name"
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }
}

public struct DesktopSkillSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let location: String?
    public let auxiliaryFiles: [String]?

    enum CodingKeys: String, CodingKey {
        case name, description, location
        case auxiliaryFiles = "auxiliary_files"
    }
}

public struct DesktopSkillDetail: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let content: String
    public let location: String?
    public let auxiliaryFiles: [String]?

    enum CodingKeys: String, CodingKey {
        case name, description, content, location
        case auxiliaryFiles = "auxiliary_files"
    }
}

public struct DesktopTaskEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let eventType: String
    public let summary: String?
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, summary
        case eventType = "event_type"
        case createdAt = "created_at"
    }
}

public struct DesktopTaskDetail: Codable, Equatable, Sendable {
    public let task: DesktopTask
    public let runs: [DesktopRunInfo]
    public let artifacts: [DesktopArtifact]
    public let events: [DesktopTaskEvent]
}

public struct DesktopSessionSummary: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { sessionID }
    public let sessionID: String
    public let title: String
    public let workspace: String?
    public let model: String?
    public let provider: String?
    public let agent: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case title, workspace, model, provider, agent
        case sessionID = "session_id"
        case updatedAt = "updated_at"
    }

    public init(
        sessionID: String,
        title: String,
        workspace: String? = nil,
        model: String? = nil,
        provider: String? = nil,
        agent: String? = nil,
        updatedAt: String? = nil
    ) {
        self.sessionID = sessionID
        self.title = title
        self.workspace = workspace
        self.model = model
        self.provider = provider
        self.agent = agent
        self.updatedAt = updatedAt
    }
}

public struct DesktopProviderInfo: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let type: String
    public let isDefault: Bool
    public let enabled: Bool
    public let extraModels: [String]

    enum CodingKeys: String, CodingKey {
        case name, type, enabled
        case displayName = "display_name"
        case isDefault = "is_default"
        case extraModels = "extra_models"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? name
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        extraModels = try c.decodeIfPresent([String].self, forKey: .extraModels) ?? []
    }
}

public struct DesktopModelEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let ownedBy: String?
    public let reasoningEfforts: [String]?

    enum CodingKeys: String, CodingKey {
        case id
        case ownedBy = "owned_by"
        case reasoningEfforts = "reasoning_efforts"
    }

    public init(id: String, ownedBy: String? = nil, reasoningEfforts: [String]? = nil) {
        self.id = id
        self.ownedBy = ownedBy
        self.reasoningEfforts = reasoningEfforts
    }
}

public struct DesktopACPModelOption: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct DesktopACPModels: Codable, Equatable, Sendable {
    public let available: Bool
    public let models: [DesktopACPModelOption]
    public let thinkingLevels: [String]
    public let defaultModel: String
    public let defaultThinkingLevel: String

    enum CodingKeys: String, CodingKey {
        case available, models
        case thinkingLevels = "thinking_levels"
        case defaultModel = "default_model"
        case defaultThinkingLevel = "default_thinking_level"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        models = try c.decodeIfPresent([DesktopACPModelOption].self, forKey: .models) ?? []
        thinkingLevels = try c.decodeIfPresent([String].self, forKey: .thinkingLevels) ?? []
        defaultModel = try c.decodeIfPresent(String.self, forKey: .defaultModel) ?? ""
        defaultThinkingLevel = try c.decodeIfPresent(String.self, forKey: .defaultThinkingLevel) ?? ""
    }
}

public struct DesktopWebSearchHit: Codable, Equatable, Sendable, Identifiable {
    public var id: String { url }
    public let title: String
    public let url: String
    public let snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

public struct HandoffResult: Codable, Equatable, Sendable {
    public let taskID: Int
    public let sessionID: String
    public let status: String

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case sessionID = "session_id"
        case status
    }
}

public struct UploadedDesktopFile: Codable, Equatable, Sendable {
    public let file: String
    public let size: Int
    public let path: String

    public init(file: String, size: Int, path: String) {
        self.file = file
        self.size = size
        self.path = path
    }
}

/// Active desktop agent / sub-agent snapshot returned by `GET /api/mobile/dashboard`.
public struct DesktopRunningAgent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String {
        if let subAgentID, !subAgentID.isEmpty { return "\(sessionID)#\(subAgentID)" }
        return sessionID
    }
    public let sessionID: String
    public let model: String
    public let status: String
    public let elapsed: Double
    public let workspace: String
    public let title: String
    public let subAgentID: String?
    public let agentName: String?
    public let displayName: String?
    public let task: String?

    enum CodingKeys: String, CodingKey {
        case model, status, elapsed, workspace, title, task
        case sessionID = "session_id"
        case subAgentID = "sub_agent_id"
        case agentName = "agent_name"
        case displayName = "display_name"
    }

    public var isSubAgent: Bool { !(subAgentID ?? "").isEmpty }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "running"
        elapsed = try c.decodeIfPresent(Double.self, forKey: .elapsed) ?? 0
        workspace = try c.decodeIfPresent(String.self, forKey: .workspace) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subAgentID = try c.decodeIfPresent(String.self, forKey: .subAgentID)
        agentName = try c.decodeIfPresent(String.self, forKey: .agentName)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        task = try c.decodeIfPresent(String.self, forKey: .task)
    }

    public init(
        sessionID: String,
        model: String = "",
        status: String = "running",
        elapsed: Double = 0,
        workspace: String = "",
        title: String = "",
        subAgentID: String? = nil,
        agentName: String? = nil,
        displayName: String? = nil,
        task: String? = nil
    ) {
        self.sessionID = sessionID
        self.model = model
        self.status = status
        self.elapsed = elapsed
        self.workspace = workspace
        self.title = title
        self.subAgentID = subAgentID
        self.agentName = agentName
        self.displayName = displayName
        self.task = task
    }
}

/// Aggregated payload returned by `GET /api/mobile/dashboard`.
public struct DesktopDashboardResponse: Codable, Equatable, Sendable {
    public let requests: [DesktopRequest]?
    public let running: [DesktopRunningAgent]?
    public let tasks: [DesktopTask]?
    public let sessions: [DesktopSessionSummary]?
    public let curtain: DesktopCurtainStatus?
    public let errors: [String]

    enum CodingKeys: String, CodingKey {
        case requests, running, tasks, sessions, curtain, errors
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requests = try c.decodeIfPresent([DesktopRequest].self, forKey: .requests)
        running = try c.decodeIfPresent([DesktopRunningAgent].self, forKey: .running)
        tasks = try c.decodeIfPresent([DesktopTask].self, forKey: .tasks)
        sessions = try c.decodeIfPresent([DesktopSessionSummary].self, forKey: .sessions)
        curtain = try c.decodeIfPresent(DesktopCurtainStatus.self, forKey: .curtain)
        errors = try c.decodeIfPresent([String].self, forKey: .errors) ?? []
    }
}

/// Lightweight conversation timeline node from `GET /api/sessions/{id}/outline` (0.22.3).
public struct DesktopOutlinePoint: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let sequence: Int
    public let createdAt: String?
    public let preview: String
    public let replyChars: Int
    public let visualOutputs: Int
    public let toolCalls: Int
    public let resultChars: Int
    public let iterations: Int
    public let elapsed: Double?

    enum CodingKeys: String, CodingKey {
        case id, sequence, preview, iterations, elapsed
        case createdAt = "created_at"
        case replyChars = "reply_chars"
        case visualOutputs = "visual_outputs"
        case toolCalls = "tool_calls"
        case resultChars = "result_chars"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        sequence = try c.decode(Int.self, forKey: .sequence)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
        replyChars = try c.decodeIfPresent(Int.self, forKey: .replyChars) ?? 0
        visualOutputs = try c.decodeIfPresent(Int.self, forKey: .visualOutputs) ?? 0
        toolCalls = try c.decodeIfPresent(Int.self, forKey: .toolCalls) ?? 0
        resultChars = try c.decodeIfPresent(Int.self, forKey: .resultChars) ?? 0
        iterations = try c.decodeIfPresent(Int.self, forKey: .iterations) ?? 0
        elapsed = try c.decodeIfPresent(Double.self, forKey: .elapsed)
    }

    public init(
        id: Int,
        sequence: Int,
        createdAt: String? = nil,
        preview: String,
        replyChars: Int = 0,
        visualOutputs: Int = 0,
        toolCalls: Int = 0,
        resultChars: Int = 0,
        iterations: Int = 0,
        elapsed: Double? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.createdAt = createdAt
        self.preview = preview
        self.replyChars = replyChars
        self.visualOutputs = visualOutputs
        self.toolCalls = toolCalls
        self.resultChars = resultChars
        self.iterations = iterations
        self.elapsed = elapsed
    }
}

/// Snapshot returned by `GET /api/push/status`.
public struct DesktopPushStatus: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let provider: String
    public let deepLinkBase: String
    public let deepLinkTarget: String
    public let nativeScheme: String
    public let notifyTaskDone: Bool
    public let notifyTaskWaiting: Bool
    public let notifyScheduleResult: Bool
    public let notifyEmailSummary: Bool
    public let sound: String
    public let timeSensitive: Bool
    public let configured: Bool
    public let savedAt: String
    public let barkServer: String
    public let barkDeviceKeyMasked: String
    public let ntfyServer: String
    public let ntfyTopicMasked: String

    private struct NestedConfig: Decodable {
        let barkServer: String?
        let barkDeviceKey: String?
        let ntfyServer: String?
        let ntfyTopic: String?

        enum CodingKeys: String, CodingKey {
            case barkServer = "bark_server"
            case barkDeviceKey = "bark_device_key"
            case ntfyServer = "ntfy_server"
            case ntfyTopic = "ntfy_topic"
        }
    }

    enum CodingKeys: String, CodingKey {
        case enabled, provider, sound, configured, config
        case deepLinkBase = "deep_link_base"
        case deepLinkTarget = "deep_link_target"
        case nativeScheme = "native_scheme"
        case notifyTaskDone = "notify_task_done"
        case notifyTaskWaiting = "notify_task_waiting"
        case notifyScheduleResult = "notify_schedule_result"
        case notifyEmailSummary = "notify_email_summary"
        case timeSensitive = "time_sensitive"
        case savedAt = "saved_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "bark"
        deepLinkBase = try c.decodeIfPresent(String.self, forKey: .deepLinkBase) ?? ""
        deepLinkTarget = try c.decodeIfPresent(String.self, forKey: .deepLinkTarget) ?? "web"
        nativeScheme = try c.decodeIfPresent(String.self, forKey: .nativeScheme) ?? "crabagent"
        notifyTaskDone = try c.decodeIfPresent(Bool.self, forKey: .notifyTaskDone) ?? true
        notifyTaskWaiting = try c.decodeIfPresent(Bool.self, forKey: .notifyTaskWaiting) ?? true
        notifyScheduleResult = try c.decodeIfPresent(Bool.self, forKey: .notifyScheduleResult) ?? true
        notifyEmailSummary = try c.decodeIfPresent(Bool.self, forKey: .notifyEmailSummary) ?? false
        sound = try c.decodeIfPresent(String.self, forKey: .sound) ?? "minuet"
        timeSensitive = try c.decodeIfPresent(Bool.self, forKey: .timeSensitive) ?? true
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        savedAt = try c.decodeIfPresent(String.self, forKey: .savedAt) ?? ""
        let nested = try c.decodeIfPresent(NestedConfig.self, forKey: .config)
        barkServer = nested?.barkServer ?? "https://api.day.app"
        barkDeviceKeyMasked = nested?.barkDeviceKey ?? ""
        ntfyServer = nested?.ntfyServer ?? "https://ntfy.sh"
        ntfyTopicMasked = nested?.ntfyTopic ?? ""
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(provider, forKey: .provider)
        try c.encode(deepLinkBase, forKey: .deepLinkBase)
        try c.encode(deepLinkTarget, forKey: .deepLinkTarget)
        try c.encode(nativeScheme, forKey: .nativeScheme)
        try c.encode(notifyTaskDone, forKey: .notifyTaskDone)
        try c.encode(notifyTaskWaiting, forKey: .notifyTaskWaiting)
        try c.encode(notifyScheduleResult, forKey: .notifyScheduleResult)
        try c.encode(notifyEmailSummary, forKey: .notifyEmailSummary)
        try c.encode(sound, forKey: .sound)
        try c.encode(timeSensitive, forKey: .timeSensitive)
        try c.encode(configured, forKey: .configured)
        try c.encode(savedAt, forKey: .savedAt)
    }

    public var usesNativeAppLinks: Bool {
        deepLinkTarget == "native" && !nativeScheme.isEmpty
    }
}

/// Partial update payload for `PUT /api/push/config`.
public struct DesktopPushConfigUpdate: Codable, Equatable, Sendable {
    public var enabled: Bool?
    public var provider: String?
    public var barkServer: String?
    public var barkDeviceKey: String?
    public var ntfyServer: String?
    public var ntfyTopic: String?
    public var deepLinkBase: String?
    public var deepLinkTarget: String?
    public var nativeScheme: String?
    public var notifyTaskDone: Bool?
    public var notifyTaskWaiting: Bool?
    public var notifyScheduleResult: Bool?
    public var notifyEmailSummary: Bool?
    public var sound: String?
    public var timeSensitive: Bool?

    enum CodingKeys: String, CodingKey {
        case enabled, provider, sound
        case barkServer = "bark_server"
        case barkDeviceKey = "bark_device_key"
        case ntfyServer = "ntfy_server"
        case ntfyTopic = "ntfy_topic"
        case deepLinkBase = "deep_link_base"
        case deepLinkTarget = "deep_link_target"
        case nativeScheme = "native_scheme"
        case notifyTaskDone = "notify_task_done"
        case notifyTaskWaiting = "notify_task_waiting"
        case notifyScheduleResult = "notify_schedule_result"
        case notifyEmailSummary = "notify_email_summary"
        case timeSensitive = "time_sensitive"
    }

    public init(
        enabled: Bool? = nil,
        provider: String? = nil,
        barkServer: String? = nil,
        barkDeviceKey: String? = nil,
        ntfyServer: String? = nil,
        ntfyTopic: String? = nil,
        deepLinkBase: String? = nil,
        deepLinkTarget: String? = nil,
        nativeScheme: String? = nil,
        notifyTaskDone: Bool? = nil,
        notifyTaskWaiting: Bool? = nil,
        notifyScheduleResult: Bool? = nil,
        notifyEmailSummary: Bool? = nil,
        sound: String? = nil,
        timeSensitive: Bool? = nil
    ) {
        self.enabled = enabled
        self.provider = provider
        self.barkServer = barkServer
        self.barkDeviceKey = barkDeviceKey
        self.ntfyServer = ntfyServer
        self.ntfyTopic = ntfyTopic
        self.deepLinkBase = deepLinkBase
        self.deepLinkTarget = deepLinkTarget
        self.nativeScheme = nativeScheme
        self.notifyTaskDone = notifyTaskDone
        self.notifyTaskWaiting = notifyTaskWaiting
        self.notifyScheduleResult = notifyScheduleResult
        self.notifyEmailSummary = notifyEmailSummary
        self.sound = sound
        self.timeSensitive = timeSensitive
    }
}

/// Reachability & latency check result for one saved desktop address.
public struct DesktopCandidateProbeResult: Equatable, Sendable, Identifiable {
    public var id: String { url.absoluteString }
    public let url: URL
    public let reachable: Bool
    public let latencyMs: Int?
    public let isActive: Bool
    public let transportLabel: String
    public let errorReason: String?

    public init(
        url: URL,
        reachable: Bool,
        latencyMs: Int?,
        isActive: Bool,
        transportLabel: String,
        errorReason: String? = nil
    ) {
        self.url = url
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.isActive = isActive
        self.transportLabel = transportLabel
        self.errorReason = errorReason
    }
}

/// Normalized periodic usage window (remaining-first) from `/api/providers/quota(s)`.
public struct DesktopQuotaWindow: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let group: String
    public let remainingPercent: Double
    public let usedPercent: Double
    public let remainingValue: Int?
    public let limitValue: Int?
    public let unit: String
    public let resetAt: String?
    public let resetAfterSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case id, label, group, unit
        case remainingPercent = "remaining_percent"
        case usedPercent = "used_percent"
        case remainingValue = "remaining_value"
        case limitValue = "limit_value"
        case resetAt = "reset_at"
        case resetAfterSeconds = "reset_after_seconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        remainingPercent = try c.decodeIfPresent(Double.self, forKey: .remainingPercent) ?? 0
        usedPercent = try c.decodeIfPresent(Double.self, forKey: .usedPercent) ?? max(0, 100 - remainingPercent)
        remainingValue = try c.decodeIfPresent(Int.self, forKey: .remainingValue)
        limitValue = try c.decodeIfPresent(Int.self, forKey: .limitValue)
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? ""
        resetAt = try c.decodeIfPresent(String.self, forKey: .resetAt)
        resetAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .resetAfterSeconds)
    }

    public init(
        id: String,
        label: String,
        group: String = "",
        remainingPercent: Double,
        usedPercent: Double? = nil,
        remainingValue: Int? = nil,
        limitValue: Int? = nil,
        unit: String = "",
        resetAt: String? = nil,
        resetAfterSeconds: Int? = nil
    ) {
        self.id = id
        self.label = label
        self.group = group
        self.remainingPercent = remainingPercent
        self.usedPercent = usedPercent ?? max(0, 100 - remainingPercent)
        self.remainingValue = remainingValue
        self.limitValue = limitValue
        self.unit = unit
        self.resetAt = resetAt
        self.resetAfterSeconds = resetAfterSeconds
    }

    /// Unified Chinese reset countdown matching Web `<ProviderQuotaCard />`.
    public func formattedResetCountdown(now: Date = .now) -> String {
        var secs: Int?
        if let raw = resetAt, !raw.isEmpty {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var dt = iso.date(from: raw)
            if dt == nil {
                iso.formatOptions = [.withInternetDateTime]
                dt = iso.date(from: raw)
            }
            if let dt {
                secs = max(0, Int(dt.timeIntervalSince(now).rounded(.down)))
            }
        }
        if secs == nil, let resetAfterSeconds {
            secs = max(0, resetAfterSeconds)
        }
        guard let secs else { return "" }
        if secs < 60 { return "即将重置" }
        let totalMin = secs / 60
        let days = totalMin / 1440
        let hours = (totalMin % 1440) / 60
        let mins = totalMin % 60
        if days > 0 {
            return hours > 0 ? "\(days) 天 \(hours) 小时后重置" : "\(days) 天后重置"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours) 小时 \(mins) 分后重置" : "\(hours) 小时后重置"
        }
        return "\(totalMin) 分钟后重置"
    }
}

/// Monetary balance item (separated from percentage quota).
public struct DesktopBalanceItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(currency)-\(total)" }
    public let currency: String
    public let total: String
    public let toppedUp: String
    public let granted: String

    enum CodingKeys: String, CodingKey {
        case currency, total, granted
        case toppedUp = "topped_up"
    }

    public var currencySymbol: String {
        switch currency.uppercased() {
        case "CNY", "RMB": return "¥"
        case "USD": return "$"
        case "EUR": return "€"
        default: return currency.isEmpty ? "" : "\(currency) "
        }
    }

    public var currencyName: String {
        switch currency.uppercased() {
        case "CNY", "RMB": return "人民币"
        case "USD": return "美元"
        case "EUR": return "欧元"
        default: return currency.isEmpty ? "账户余额" : currency
        }
    }
}

public struct DesktopQuotaCredits: Codable, Equatable, Sendable {
    public let unlimited: Bool
    public let hasCredits: Bool
    public let balance: String

    enum CodingKeys: String, CodingKey {
        case unlimited, balance
        case hasCredits = "has_credits"
    }
}

/// Unified quota (`kind == "quota"`) or balance (`kind == "balance"`) card for one desktop provider.
public struct DesktopProviderQuota: Codable, Equatable, Sendable, Identifiable {
    public var id: String { providerName }
    public let kind: String
    public let providerName: String
    public let displayName: String
    public let providerType: String
    public let status: String
    public let statusLabel: String
    public let plan: String
    public let account: String
    public let windows: [DesktopQuotaWindow]
    public let balances: [DesktopBalanceItem]
    public let credits: DesktopQuotaCredits?
    public let error: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case kind, status, plan, account, windows, balances, credits, error
        case providerName = "provider_name"
        case displayName = "display_name"
        case providerType = "provider_type"
        case statusLabel = "status_label"
        case updatedAt = "updated_at"
    }

    public var isBalance: Bool { kind == "balance" }
    public var isQuota: Bool { kind != "balance" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "quota"
        providerName = try c.decode(String.self, forKey: .providerName)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? providerName
        providerType = try c.decodeIfPresent(String.self, forKey: .providerType) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "ok"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? "正常"
        plan = try c.decodeIfPresent(String.self, forKey: .plan) ?? ""
        account = try c.decodeIfPresent(String.self, forKey: .account) ?? ""
        windows = try c.decodeIfPresent([DesktopQuotaWindow].self, forKey: .windows) ?? []
        balances = try c.decodeIfPresent([DesktopBalanceItem].self, forKey: .balances) ?? []
        credits = try c.decodeIfPresent(DesktopQuotaCredits.self, forKey: .credits)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct DesktopQuotaError: Codable, Equatable, Sendable, Identifiable {
    public var id: String { providerName }
    public let providerName: String
    public let displayName: String
    public let providerType: String
    public let error: String

    enum CodingKeys: String, CodingKey {
        case error
        case providerName = "provider_name"
        case displayName = "display_name"
        case providerType = "provider_type"
    }
}

public struct DesktopQuotasResponse: Codable, Equatable, Sendable {
    public let items: [DesktopProviderQuota]
    public let errors: [DesktopQuotaError]

    public init(items: [DesktopProviderQuota] = [], errors: [DesktopQuotaError] = []) {
        self.items = items
        self.errors = errors
    }
}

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
    private func sendWithFailover(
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

    private func sendGETWithFailover(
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

    private func makeRequest(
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

    private func percentEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw DesktopLinkError.invalidResponse }
    }

    private func mapFailure(_ status: Int, _ data: Data) -> DesktopLinkError {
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

// MARK: - Multiple desktops

public enum DesktopPlatform: String, Equatable, Sendable {
    case mac
    case windows
    case linux
    case unknown

    public var iconName: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .windows: return "pc"
        case .linux: return "server.rack"
        case .unknown: return "desktopcomputer"
        }
    }

    public var label: String {
        switch self {
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .linux: return "Linux"
        case .unknown: return "电脑"
        }
    }
}

/// Pending approval or input request tagged with its originating desktop so
/// multi-desktop views can display and resolve requests across all paired computers.
public struct AggregatedDesktopRequest: Identifiable, Sendable {
    public let desktopID: UUID
    public let desktopName: String
    public let desktopShortName: String
    public let platformIcon: String
    public let request: DesktopRequest
    public var id: String { "\(desktopID.uuidString)-\(request.requestKey)" }

    public init(
        desktopID: UUID,
        desktopName: String,
        desktopShortName: String,
        platformIcon: String,
        request: DesktopRequest
    ) {
        self.desktopID = desktopID
        self.desktopName = desktopName
        self.desktopShortName = desktopShortName
        self.platformIcon = platformIcon
        self.request = request
    }
}

/// One paired desktop. The phone may know several (home PC, office Mac) and
/// the assistant asks which one when it hands work off.
public struct PairedDesktop: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var link: DesktopLinkConfig

    public init(id: UUID = UUID(), name: String, link: DesktopLinkConfig) {
        self.id = id
        self.name = name
        self.link = link
    }

    /// Best-effort OS inference from workspace path and device name so Windows
    /// and Linux hosts get accurate icons and labels instead of hardcoded "Mac".
    public var inferredPlatform: DesktopPlatform {
        let ws = link.defaultWorkspace.trimmingCharacters(in: .whitespacesAndNewlines)
        if ws.contains("\\") { return .windows }
        if ws.count >= 2 {
            let chars = Array(ws)
            if chars[0].isLetter && chars[1] == ":" { return .windows }
        }
        if ws.hasPrefix("/Users/") { return .mac }
        if ws.hasPrefix("/home/") || ws.hasPrefix("/root/") { return .linux }
        let lower = name.lowercased()
        if lower.contains("mac") || lower.contains("mbp") || lower.contains("imac") { return .mac }
        if lower.contains("win") || lower.contains("pc") { return .windows }
        if lower.contains("linux") || lower.contains("ubuntu") || lower.contains("debian") { return .linux }
        return .unknown
    }

    public var platformIconName: String { inferredPlatform.iconName }
    public var platformLabel: String { inferredPlatform.label }

    /// Concise display name for switcher chips: strips Tailscale MagicDNS suffixes
    /// (`host.tailxxxx.ts.net` -> `host`) while keeping custom user names intact.
    public var shortDisplayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return link.serverURL.host ?? "电脑" }
        let lower = trimmed.lowercased()
        if lower.hasSuffix(".ts.net"), let dot = trimmed.firstIndex(of: "."), dot > trimmed.startIndex {
            return String(trimmed[..<dot])
        }
        return trimmed
    }
}

/// Owns every desktop the phone is paired with. The active one is what the
/// "桌面" tab and notifications default to; the assistant's handoff tool
/// presents the whole list so the user can pick.
@MainActor
@Observable
public final class DesktopManager {
    public private(set) var desktops: [PairedDesktop] = []
    public private(set) var activeID: UUID?
    /// Per-desktop link objects, keyed by desktop id. Created lazily.
    @ObservationIgnored private var links: [UUID: DesktopLink] = [:]
    @ObservationIgnored private var lastInactiveRefreshAt: Date?
    private let transport: any DesktopTransport
    private let store: any DesktopManagerStore
    private let deviceName: String

    public init(
        transport: any DesktopTransport = URLSessionDesktopTransport(),
        store: any DesktopManagerStore = KeychainDesktopManagerStore(),
        deviceName: String = "iPhone"
    ) {
        self.transport = transport
        self.store = store
        self.deviceName = deviceName
        desktops = store.load()
        activeID = store.loadActive() ?? desktops.first?.id
    }

    public var active: PairedDesktop? { desktops.first { $0.id == activeID } }

    public var hasDesktop: Bool { !desktops.isEmpty }

    public func link(for desktop: PairedDesktop) -> DesktopLink {
        if let existing = links[desktop.id] { return existing }
        let backing = ManagedDesktopLinkStore(desktopID: desktop.id, initial: desktop.link, managerStore: store)
        let created = DesktopLink(transport: transport, store: backing, deviceName: deviceName)
        let desktopID = desktop.id
        created.onConfigChanged = { [weak self] updated in
            self?.updateConfig(desktopID, updated)
        }
        links[desktop.id] = created
        return created
    }

    public var activeLink: DesktopLink? { active.map(link(for:)) }

    public func link(for id: UUID) -> DesktopLink? {
        guard let desktop = desktops.first(where: { $0.id == id }) else { return nil }
        return link(for: desktop)
    }

    public var allLinks: [(desktop: PairedDesktop, link: DesktopLink)] {
        desktops.map { ($0, link(for: $0)) }
    }

    /// Combined pending approval/input requests across every paired desktop.
    public var totalPendingApprovals: Int {
        desktops.reduce(0) { $0 + link(for: $1).requests.count }
    }

    /// Combined active agents currently running across every paired desktop.
    public var totalRunningAgents: Int {
        desktops.reduce(0) { $0 + link(for: $1).runningAgents.count }
    }

    /// Count of paired desktops currently confirmed reachable.
    public var onlineDesktopCount: Int {
        desktops.reduce(0) { count, d in
            if case .reachable = link(for: d).reachability, link(for: d).config != nil {
                return count + 1
            }
            return count
        }
    }

    /// Pending requests across all paired desktops, active desktop first.
    public var allPendingRequests: [AggregatedDesktopRequest] {
        let ordered = desktops.sorted { lhs, rhs in
            if lhs.id == activeID { return true }
            if rhs.id == activeID { return false }
            return false
        }
        var out: [AggregatedDesktopRequest] = []
        for d in ordered {
            let dLink = link(for: d)
            for req in dLink.requests {
                out.append(AggregatedDesktopRequest(
                    desktopID: d.id,
                    desktopName: d.name,
                    desktopShortName: d.shortDisplayName,
                    platformIcon: d.platformIconName,
                    request: req
                ))
            }
        }
        return out
    }

    /// Pending requests belonging to paired desktops other than the currently active one.
    public var otherDesktopPendingRequests: [AggregatedDesktopRequest] {
        allPendingRequests.filter { $0.desktopID != activeID }
    }

    /// Probe every paired desktop concurrently.
    public func probeAll(timeout: TimeInterval = 6.0) async {
        let targets = allLinks.filter { $0.link.config != nil }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    await dLink.probe(timeout: timeout, silent: true)
                }
            }
        }
    }

    /// Probe (when offline/checking) and refresh every paired desktop concurrently
    /// so badges, multi-device status dots, and cross-desktop approvals stay live.
    public func refreshAll(force: Bool = false) async {
        let targets = allLinks.filter { $0.link.config != nil }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    let needsProbe = await MainActor.run {
                        if case .reachable = dLink.reachability { return false }
                        return true
                    }
                    if needsProbe {
                        await dLink.probe(timeout: 6.0, silent: true)
                    }
                    let isReachable = await MainActor.run {
                        if case .reachable = dLink.reachability { return true }
                        return false
                    }
                    if isReachable {
                        await dLink.refresh(force: force)
                    }
                }
            }
        }
    }

    /// Concurrently probe & refresh all non-active desktops without blocking the active one.
    /// Applies a short cooldown (`minInterval`) when `force == false` so rapid
    /// back-and-forth switching never hammers offline or recently checked hosts.
    public func refreshInactiveDesktops(force: Bool = false, minInterval: TimeInterval = 15) async {
        let now = Date()
        if !force, let last = lastInactiveRefreshAt, now.timeIntervalSince(last) < minInterval {
            return
        }
        let currentActive = activeID
        let targets = allLinks.filter { $0.desktop.id != currentActive && $0.link.config != nil }
        guard !targets.isEmpty else { return }
        lastInactiveRefreshAt = now
        await withTaskGroup(of: Void.self) { group in
            for (_, dLink) in targets {
                group.addTask {
                    let skipProbe = await MainActor.run {
                        guard !force, case .reachable = dLink.reachability,
                              let probedAt = dLink.lastProbedAt else { return false }
                        return Date().timeIntervalSince(probedAt) < minInterval
                    }
                    if !skipProbe {
                        await dLink.probe(timeout: 6.0, silent: true)
                    }
                    let isReachable = await MainActor.run {
                        if case .reachable = dLink.reachability { return true }
                        return false
                    }
                    if isReachable {
                        await dLink.refresh(force: force)
                    }
                }
            }
        }
    }

    public func desktop(matchingHost host: String) -> PairedDesktop? {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        return desktops.first {
            $0.link.serverURL.host?.lowercased() == target
                || $0.link.candidateURLs.contains { $0.host?.lowercased() == target }
                || $0.name.lowercased() == target
                || $0.shortDisplayName.lowercased() == target
        }
    }

    /// Add (or replace) a desktop after a successful pairing. The paired
    /// address is the one that answered during probing. Returns the stored
    /// entry so callers can refer to its id.
    @discardableResult
    public func add(name: String, config: DesktopLinkConfig) -> PairedDesktop {
        let desktop = PairedDesktop(name: name.isEmpty ? "桌面端" : name, link: config)
        desktops.removeAll { $0.link.serverURL == config.serverURL }
        desktops.append(desktop)
        if activeID == nil { activeID = desktop.id }
        persist()
        return desktop
    }

    public func remove(_ id: UUID) {
        desktops.removeAll { $0.id == id }
        links[id] = nil
        if activeID == id { activeID = desktops.first?.id }
        persist()
    }

    public func rename(_ id: UUID, to name: String) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        desktops[index].name = name
        persist()
    }

    public func setActive(_ id: UUID) {
        guard desktops.contains(where: { $0.id == id }) else { return }
        activeID = id
        store.saveActive(id)
    }

    public func updateConfig(_ id: UUID, _ config: DesktopLinkConfig) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        desktops[index].link = config
        persist()
    }

    public func updateAddresses(_ id: UUID, primary: URL, alternates: [URL] = []) {
        guard let index = desktops.firstIndex(where: { $0.id == id }) else { return }
        var updated = desktops[index].link
        var merged = [primary]
        for u in alternates where !merged.contains(u) { merged.append(u) }
        updated.serverURL = primary
        updated.serverURLs = merged
        desktops[index].link = updated
        if let existingLink = links[id] {
            existingLink.updateAddresses(primary: primary, alternates: alternates)
        } else {
            persist()
        }
    }

    private func persist() {
        store.save(desktops)
        if let activeID { store.saveActive(activeID) }
    }
}

// MARK: - Storage for multiple desktops

public protocol DesktopManagerStore: Sendable {
    func load() -> [PairedDesktop]
    func save(_ desktops: [PairedDesktop])
    func loadActive() -> UUID?
    func saveActive(_ id: UUID)
}

/// Stores multiple paired desktops with their device tokens isolated in the
/// Keychain (one item per desktop id) and only non-secret metadata in
/// `UserDefaults`. Falls back to in-process memory when the Keychain is
/// unavailable (unsigned simulator builds). Automatically migrates any
/// legacy `DefaultsDesktopManagerStore` entries that carried plaintext tokens.
public final class KeychainDesktopManagerStore: DesktopManagerStore, @unchecked Sendable {
    private let service: String
    private let key: String
    private let activeKey: String
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var fallbackTokens: [UUID: String] = [:]

    public init(
        service: String = "com.crabagent.ios.desktop-link",
        defaults: UserDefaults = .standard,
        key: String = "com.crabagent.ios.desktops"
    ) {
        self.service = service
        self.defaults = defaults
        self.key = key
        self.activeKey = key + ".active"
    }

    public func load() -> [PairedDesktop] {
        guard let data = defaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode([PairedDesktop].self, from: data) else { return [] }
        var migrated = false
        for i in decoded.indices {
            let legacyToken = decoded[i].link.token
            if !legacyToken.isEmpty {
                _ = writeToken(legacyToken, for: decoded[i].id)
                migrated = true
            } else if let token = readToken(for: decoded[i].id) {
                decoded[i].link.token = token
            }
        }
        if migrated {
            // Strip plaintext tokens from UserDefaults immediately.
            persistMetadataOnly(decoded)
        }
        return decoded
    }

    public func save(_ desktops: [PairedDesktop]) {
        let oldIDs: Set<UUID> = {
            guard let data = defaults.data(forKey: key),
                  let old = try? JSONDecoder().decode([PairedDesktop].self, from: data) else { return [] }
            return Set(old.map(\.id))
        }()
        let newIDs = Set(desktops.map(\.id))
        for removed in oldIDs.subtracting(newIDs) {
            deleteToken(for: removed)
        }
        for desktop in desktops where !desktop.link.token.isEmpty {
            _ = writeToken(desktop.link.token, for: desktop.id)
        }
        persistMetadataOnly(desktops)
    }

    public func loadActive() -> UUID? {
        defaults.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
    }

    public func saveActive(_ id: UUID) {
        defaults.set(id.uuidString, forKey: activeKey)
    }

    private func persistMetadataOnly(_ desktops: [PairedDesktop]) {
        let sanitized = desktops.map { d -> PairedDesktop in
            var copy = d
            copy.link.token = ""
            return copy
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: key)
        }
    }

    private func account(for id: UUID) -> String { "desktop.\(id.uuidString.lowercased())" }

    private func readToken(for id: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            // Migrate existing items from WhenUnlocked to AfterFirstUnlock in-place.
            let target: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account(for: id),
            ]
            let attrs: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            SecItemUpdate(target as CFDictionary, attrs as CFDictionary)
            return String(data: data, encoding: .utf8)
        }
        lock.lock(); defer { lock.unlock() }
        return fallbackTokens[id]
    }

    private func writeToken(_ token: String, for id: UUID) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return true }
        lock.lock(); fallbackTokens[id] = token; lock.unlock()
        return true
    }

    private func deleteToken(for id: UUID) {
        lock.lock(); fallbackTokens[id] = nil; lock.unlock()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: id),
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// ``UserDefaults``-backed store for UI tests and unsigned simulator builds.
public final class DefaultsDesktopManagerStore: DesktopManagerStore, @unchecked Sendable {
    private let key: String
    private let activeKey: String
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard, key: String = "com.crabagent.ios.desktops") {
        self.defaults = defaults
        self.key = key
        self.activeKey = key + ".active"
    }

    public func load() -> [PairedDesktop] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PairedDesktop].self, from: data)) ?? []
    }

    public func save(_ desktops: [PairedDesktop]) {
        guard let data = try? JSONEncoder().encode(desktops) else { return }
        defaults.set(data, forKey: key)
    }

    public func loadActive() -> UUID? {
        defaults.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
    }

    public func saveActive(_ id: UUID) {
        defaults.set(id.uuidString, forKey: activeKey)
    }
}

/// Presents one desktop's config to its `DesktopLink` and recovers the Keychain
/// token from `DesktopManagerStore` if the app was prewarmed while locked.
final class ManagedDesktopLinkStore: DesktopLinkStore, @unchecked Sendable {
    private let lock = NSLock()
    private let desktopID: UUID
    private let managerStore: any DesktopManagerStore
    private var cfg: DesktopLinkConfig?

    init(desktopID: UUID, initial: DesktopLinkConfig, managerStore: any DesktopManagerStore) {
        self.desktopID = desktopID
        self.managerStore = managerStore
        self.cfg = initial
    }

    func load() -> DesktopLinkConfig? {
        lock.lock()
        let current = cfg
        lock.unlock()
        if let current, !current.token.isEmpty {
            return current
        }
        if let fresh = managerStore.load().first(where: { $0.id == desktopID }), !fresh.link.token.isEmpty {
            lock.lock()
            var merged = current ?? fresh.link
            merged.token = fresh.link.token
            cfg = merged
            lock.unlock()
            return merged
        }
        return current
    }

    func save(_ config: DesktopLinkConfig) -> Bool {
        lock.lock()
        cfg = config
        lock.unlock()
        return true
    }

    func clear() -> Bool {
        lock.lock()
        cfg = nil
        lock.unlock()
        return true
    }
}


/// One page returned by `GET /api/sessions/{session_id}/message-page`.
public struct DesktopMessagePage: Codable, Equatable, Sendable {
    public let messages: [DesktopMessage]
    public let hasMore: Bool
    public let branch: String

    enum CodingKeys: String, CodingKey {
        case messages, branch
        case hasMore = "has_more"
    }

    public init(messages: [DesktopMessage], hasMore: Bool, branch: String = "main") {
        self.messages = messages
        self.hasMore = hasMore
        self.branch = branch
    }
}

/// Cursor-paginated history state for one desktop session, mirroring the
/// desktop frontend's `ChatHistory` (`frontend/src/lib/chatHistory.ts`):
/// initial load fetches only the latest page, scrolling up prepends older
/// pages via `before`, and refreshes incrementally catch up the tail via
/// `after` without discarding previously loaded older pages.
@MainActor
@Observable
public final class DesktopMessageHistory {
    public private(set) var rows: [DesktopMessage] = []
    public private(set) var branch: String = ""
    public private(set) var hasMore: Bool = false
    public private(set) var legacyFallback: Bool = false
    private var syncRevision: Int = 0

    public init() {}

    /// Load the latest page (on first load) or incrementally catch up the tail
    /// while keeping already-loaded older pages intact. Falls back gracefully
    /// to `/messages` against older desktop servers that lack `/message-page`.
    public func syncLatest(
        using link: DesktopLink,
        sessionID: String,
        limit: Int = 100
    ) async throws {
        syncRevision &+= 1
        let revision = syncRevision

        if legacyFallback {
            let loaded = try await link.messages(sessionID: sessionID)
            guard revision == syncRevision else { return }
            rows = loaded
            hasMore = false
            return
        }

        if !rows.isEmpty {
            let anchorIndex = max(0, rows.count - 9)
            let anchor = rows[anchorIndex]
            if let anchorSeq = anchor.sequence {
                let inclusive = rows.count <= 8
                var afterCursor = inclusive ? "\(anchorSeq):\(anchor.id - 1)" : "\(anchorSeq):\(anchor.id)"
                var tail: [DesktopMessage] = []
                do {
                    while true {
                        let page = try await link.messagePage(
                            sessionID: sessionID,
                            limit: limit,
                            after: afterCursor,
                            branch: branch.isEmpty ? nil : branch
                        )
                        guard revision == syncRevision else { return }
                        tail.append(contentsOf: page.messages)
                        if !page.hasMore { break }
                        guard let last = page.messages.last, let lastCursor = last.cursor else { break }
                        afterCursor = lastCursor
                    }
                    if let at = rows.firstIndex(where: { $0.id == anchor.id }) {
                        let start = inclusive ? at : at + 1
                        if tail.first?.id == rows[safe: start]?.id || start >= rows.count {
                            rows = Array(rows.prefix(start)) + tail
                            return
                        }
                    }
                } catch DesktopLinkError.http(404, _) {
                    guard revision == syncRevision else { return }
                    legacyFallback = true
                    rows = try await link.messages(sessionID: sessionID)
                    hasMore = false
                    return
                }
            }
        }

        do {
            let page = try await link.messagePage(
                sessionID: sessionID,
                limit: limit,
                branch: branch.isEmpty ? nil : branch
            )
            guard revision == syncRevision else { return }
            rows = page.messages
            branch = page.branch
            hasMore = page.hasMore
        } catch DesktopLinkError.http(404, _) {
            guard revision == syncRevision else { return }
            legacyFallback = true
            rows = try await link.messages(sessionID: sessionID)
            hasMore = false
        }
    }

    /// Prepend the next older page using `before=<sequence>:<id>`.
    /// Returns `true` when new older rows were prepended.
    @discardableResult
    public func loadOlder(
        using link: DesktopLink,
        sessionID: String,
        limit: Int = 100
    ) async throws -> Bool {
        guard hasMore, !legacyFallback, let first = rows.first, let before = first.cursor else {
            return false
        }
        let page = try await link.messagePage(
            sessionID: sessionID,
            limit: limit,
            before: before,
            branch: branch.isEmpty ? nil : branch
        )
        // Guard against concurrent resets replacing the head row.
        guard rows.first?.id == first.id else { return false }
        let existingIDs = Set(rows.map(\.id))
        let fresh = page.messages.filter { !existingIDs.contains($0.id) }
        rows = fresh + rows
        hasMore = page.hasMore
        return !fresh.isEmpty
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// One message in a desktop conversation (what the phone reads back).
public struct DesktopMessage: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let sequence: Int?
    public let role: String
    public let content: String
    public let createdAt: String?
    public let reasoningContent: String?
    public let name: String?
    public let hasImages: Bool?

    enum CodingKeys: String, CodingKey {
        case id, sequence, role, content, name
        case createdAt = "created_at"
        case reasoningContent = "reasoning_content"
        case hasImages = "has_images"
    }

    public init(
        id: Int,
        sequence: Int? = nil,
        role: String,
        content: String,
        createdAt: String? = nil,
        reasoningContent: String? = nil,
        name: String? = nil,
        hasImages: Bool? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.reasoningContent = reasoningContent
        self.name = name
        self.hasImages = hasImages
    }

    /// Exclusive pagination cursor matching backend `/message-page`.
    public var cursor: String? {
        sequence.map { "\($0):\(id)" }
    }

    /// Agent replies are the ones worth showing on the phone.
    public var isAssistant: Bool { role == "assistant" }

    /// 0.22.3 visual tool output envelope (`role == "user"` carrying
    /// `Visual output returned by tool \`<name>\`. Inspect it directly.` + image block).
    public var visualToolName: String? {
        guard role == "user" else { return nil }
        let text = displayContent.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Visual output returned by tool `"
        let suffix = "`. Inspect it directly."
        guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
        let start = text.index(text.startIndex, offsetBy: prefix.count)
        let end = text.index(text.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let tool = String(text[start..<end])
        return tool.contains("\n") ? nil : tool
    }

    public var isVisualToolOutput: Bool { visualToolName != nil }

    /// Parsed status for persisted `role == "tool_confirm"` audit rows.
    public var toolConfirmStatus: String? {
        guard role == "tool_confirm",
              let data = content.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["status"] as? String
    }

    public var toolConfirmSummary: String? {
        guard role == "tool_confirm",
              let data = content.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["args_summary"] as? String
    }

    /// Multimodal messages persisted with `images` come back from `/messages` with
    /// `content` serialised as a JSON array of `{"type":"text","text":...}` and
    /// `{"type":"image_url",...}` blocks. Extract the plain text for rendering.
    public var displayContent: String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8),
              let blocks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !blocks.isEmpty,
              blocks.allSatisfy({
                  let t = $0["type"] as? String
                  return t == "text" || t == "image_url"
              })
        else {
            return content
        }
        let texts = blocks.compactMap { block -> String? in
            guard (block["type"] as? String) == "text",
                  let t = block["text"] as? String,
                  !t.isEmpty else { return nil }
            return t
        }
        return texts.joined(separator: "\n")
    }
}
