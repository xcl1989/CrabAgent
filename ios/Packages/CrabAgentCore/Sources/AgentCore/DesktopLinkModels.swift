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
