import Foundation
import ProviderKit
import WorkStore

/// What the UI needs to show an L2 approval dialog (design §7): the
/// action as the model phrased it, a safe preview and the digest the
/// decision is bound to.
public struct PendingApproval: Sendable, Equatable {
    public let requestID: String
    public let taskID: String
    public let runID: String
    public let executionID: String
    public let toolName: String
    /// Skill identifier for `run_skill_script` (parsed from `"<skill>:<path>"`),
    /// so the UI can offer "always trust this skill".
    public let skillName: String?
    /// Human-readable summary (format + first line of content for
    /// artifacts; never the full payload).
    public let summary: String
    public let argumentsDigest: String
    public let expiresAt: Date

    public init(
        requestID: String,
        taskID: String,
        runID: String,
        executionID: String,
        toolName: String,
        skillName: String? = nil,
        summary: String,
        argumentsDigest: String,
        expiresAt: Date
    ) {
        self.requestID = requestID
        self.taskID = taskID
        self.runID = runID
        self.executionID = executionID
        self.toolName = toolName
        self.skillName = skillName
        self.summary = summary
        self.argumentsDigest = argumentsDigest
        self.expiresAt = expiresAt
    }
}

/// Decision point for L2 actions. The coordinator calls `decide` *after*
/// the model's stream has finished (no HTTP request is held open) and
/// before the tool executes. The UI presents the request and returns the
/// user's answer; tests script it.
public protocol ApprovalGate: Sendable {
    func decide(_ request: PendingApproval) async -> Bool
}

/// Default gate when the UI did not install one: refuse. A write tool
/// must never run just because nobody was watching.
public struct RefusingApprovalGate: ApprovalGate {
    public init() {}
    public func decide(_ request: PendingApproval) async -> Bool { false }
}

/// Orchestrates model turns against the store and the tool registry.
///
/// Loop (design §4.1): request → assemble → only on a protocol terminal
/// frame persist prepared calls → claim each → execute → commit receipt →
/// feed results back as tool messages → next turn, until the model replies
/// with text only or the budget is exhausted. Every step is resumable from
/// the last committed checkpoint.
public actor RunCoordinator {
    public struct Budget: Sendable, Equatable {
        /// Maximum model turns per run, or `nil` for unlimited.
        public var maxModelTurns: Int?
        /// Maximum tool calls per run, or `nil` for unlimited.
        public var maxToolCalls: Int?
        public static let unlimited = Budget(maxModelTurns: nil, maxToolCalls: nil)
        public init(maxModelTurns: Int? = nil, maxToolCalls: Int? = nil) {
            self.maxModelTurns = maxModelTurns
            self.maxToolCalls = maxToolCalls
        }
    }

    public enum Step: Sendable, Equatable {
        case modelTurnStarted(Int)
        case textDelta(String)
        case reasoningDelta(String)
        case toolStarted(executionID: String, name: String)
        case toolFinished(executionID: String, ok: Bool)
        /// Rich trace for UI rendering & persistence (Phase 1.2).
        case toolTrace(ToolTrace)
        /// Token usage reported by the provider for this model turn (Phase 1.5).
        case usage(TokenUsage)
        case turnCompleted
        /// Emitted right before the coordinator blocks on the approval
        /// gate so the UI can show the dialog (it also receives the
        /// request through the gate itself).
        case approvalRequested(PendingApproval)
    }

    public enum ContentPart: Sendable, Equatable {
        case text(String)
        case imageBase64(mimeType: String, base64: String)
    }

    public enum Outcome: Sendable, Equatable {
        case completed(text: String)
        case interrupted(reason: String)
        case failed(ProviderError)
    }

    public struct Message: Sendable, Equatable {
        public enum Role: String, Sendable { case system, user, assistant, tool }
        public let role: Role
        public let content: String
        /// Optional multimodal parts (OpenAI `content` array). When non-empty,
        /// `wire(_:)` serializes these instead of plain `content`.
        public let parts: [ContentPart]?
        public let toolCalls: [ToolCallAssembler.AssembledCall]
        public let toolCallID: String?
        public let name: String?
        public let thinkingBlocks: [ThinkingBlock]

        public init(
            role: Role, content: String, parts: [ContentPart]? = nil,
            toolCalls: [ToolCallAssembler.AssembledCall] = [], toolCallID: String? = nil, name: String? = nil,
            thinkingBlocks: [ThinkingBlock] = []
        ) {
            self.role = role
            self.content = content
            self.parts = parts
            self.toolCalls = toolCalls
            self.toolCallID = toolCallID
            self.name = name
            self.thinkingBlocks = thinkingBlocks
        }

        public static func system(_ text: String) -> Message { Message(role: .system, content: text) }
        public static func user(_ text: String) -> Message { Message(role: .user, content: text) }
        public static func user(_ text: String, images: [(mimeType: String, base64: String)]) -> Message {
            var parts: [ContentPart] = []
            if !text.isEmpty { parts.append(.text(text)) }
            for img in images { parts.append(.imageBase64(mimeType: img.mimeType, base64: img.base64)) }
            return Message(role: .user, content: text, parts: parts.isEmpty ? nil : parts)
        }
        public static func assistant(
            _ text: String, calls: [ToolCallAssembler.AssembledCall] = [], thinkingBlocks: [ThinkingBlock] = []
        ) -> Message {
            Message(role: .assistant, content: text, toolCalls: calls, thinkingBlocks: thinkingBlocks)
        }
        public static func tool(id: String, name: String, content: String) -> Message {
            Message(role: .tool, content: content, toolCallID: id, name: name)
        }
    }

    private let store: any WorkStoreProtocol
    private let transport: any RunCoordinatorTransport
    private let tools: ToolRegistry
    private let budget: Budget
    private let approvals: any ApprovalGate
    private let now: @Sendable () -> Date

    public init(
        store: any WorkStoreProtocol, transport: any RunCoordinatorTransport,
        tools: ToolRegistry = ToolRegistry(), budget: Budget = Budget(),
        approvals: (any ApprovalGate)? = nil, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.transport = transport
        self.tools = tools
        self.budget = budget
        self.approvals = approvals ?? RefusingApprovalGate()
        self.now = now
    }

    /// Runs the loop for `runID` starting from `history`. Emits steps as
    /// they happen; returns the terminal outcome.
    public func run(
        runID: String, history: [Message], systemPrompt: String, taskID: String? = nil,
        onStep: @Sendable @escaping (Step) -> Void = { _ in }
    ) async -> Outcome {
        var messages = history
        var turnIndex = 0
        var toolCallsUsed = 0

        while budget.maxModelTurns.map({ turnIndex < $0 }) ?? true {
            guard !_Concurrency.Task.isCancelled else { return .interrupted(reason: "cancelled") }
            turnIndex += 1
            onStep(.modelTurnStarted(turnIndex))
            let turnID = "turn\(turnIndex)"
            let wire = wireMessages(systemPrompt: systemPrompt, history: messages)
            let request = RunCoordinatorTurnRequest(runID: runID, turnID: turnID, messages: wire, tools: tools.wireSchemas())

            var assembler = ToolCallAssembler()
            var text = ""
            var thinkingBlocks: [ThinkingBlock] = []
            var finishReason: String?
            var failure: ProviderError?

            do {
                for try await event in transport.stream(request: request) {
                    switch event {
                    case .textDelta(let s):
                        text += s
                        onStep(.textDelta(s))
                    case .reasoningDelta(let s):
                        onStep(.reasoningDelta(s))
                    case .thinkingBlock(let block):
                        thinkingBlocks.append(block)
                    case .toolCallDelta(let fragment):
                        assembler.add(fragment)
                    case .usage(let u):
                        onStep(.usage(u))
                    case .turnFinished(let reason):
                        finishReason = reason
                    case .turnError(let error):
                        failure = error
                    }
                    if failure != nil { break }
                }
            } catch {
                return .failed(ProviderError(category: .network, hint: error.localizedDescription))
            }
            guard !_Concurrency.Task.isCancelled else { return .interrupted(reason: "cancelled") }
            if let failure { return .failed(failure) }
            guard finishReason != nil else {
                return .interrupted(reason: "stream ended before a completion frame")
            }

            let assembled = assembler.finish()
            if assembled.ambiguous {
                return .interrupted(reason: "ambiguous tool-call fragments")
            }

            if assembled.calls.isEmpty {
                messages.append(.assistant(text))
                onStep(.turnCompleted)
                return .completed(text: text)
            }

            // Persist complete, schema-valid calls before anything executes.
            let invalid = assembled.calls.filter { tools.validate(name: $0.name, argumentsJSON: $0.argumentsJSON) != nil }
            guard invalid.isEmpty else {
                return .interrupted(reason: "tool call failed schema validation")
            }

            // L2 gate (design §7): for every call that needs approval, park
            // the task on a user decision and ask. The model stream is
            // already finished; nothing is held open while we wait. A
            // declined call is prepared *without* an approval binding so
            // it can be committed as a refusal rather than claimed.
            var approvalByCall: [String: String] = [:]
            // L2 needs an owning task; without one nothing can be approved.
            let gatedCalls = assembled.calls.filter { tools.requiresApproval(name: $0.name) }
            let ownerTaskID = taskID ?? ""
            if !gatedCalls.isEmpty, ownerTaskID.isEmpty {
                return .interrupted(reason: "approval requested but the run has no task")
            }
            for call in gatedCalls {
                let digest = (try? Digest.digestArguments(jsonString: call.argumentsJSON)) ?? ""
                let executionID = "\(runID)/\(turnID)/\(call.id)"
                let request = TaskRequest(
                    id: "apr-\(UUID().uuidString.lowercased())", taskID: ownerTaskID, runID: runID, kind: .approval,
                    actionDigest: digest, summary: Self.approvalSummary(for: call),
                    expiresAt: now().addingTimeInterval(600)
                )
                let pending = PendingApproval(
                    requestID: request.id, taskID: ownerTaskID, runID: runID, executionID: executionID,
                    toolName: call.name, skillName: Self.approvalSkillName(for: call),
                    summary: request.summary, argumentsDigest: digest, expiresAt: request.expiresAt
                )
                guard (try? await store.commit(TaskMutations.requestUser(request, now: now()))) != nil else {
                    return .interrupted(reason: "could not persist approval request")
                }
                onStep(.approvalRequested(pending))
                let approved = await approvals.decide(pending)
                let decision = try? await store.commit(TaskMutations.decide(
                    requestID: request.id, approve: approved && !_Concurrency.Task.isCancelled, now: now()
                ))
                guard !_Concurrency.Task.isCancelled else { return .interrupted(reason: "cancelled") }
                if decision?.decision == true { approvalByCall[call.id] = request.id }
            }

            do {
                _ = try await store.commit(InvocationMutations.prepare(runID: runID, turnID: turnID, calls: assembled.calls.map {
                    PreparedCall(callID: $0.id, name: $0.name, argumentsJSON: $0.argumentsJSON, approvalID: approvalByCall[$0.id])
                }))
            } catch {
                return .interrupted(reason: "could not persist tool calls")
            }

            messages.append(.assistant(text, calls: assembled.calls, thinkingBlocks: thinkingBlocks))

            for call in assembled.calls {
                guard !_Concurrency.Task.isCancelled else { return .interrupted(reason: "cancelled") }
                if let maxToolCalls = budget.maxToolCalls, toolCallsUsed >= maxToolCalls {
                    return .interrupted(reason: "tool call budget exhausted")
                }
                toolCallsUsed += 1
                let digest = (try? Digest.digestArguments(jsonString: call.argumentsJSON)) ?? ""
                let executionID = "\(runID)/\(turnID)/\(call.id)"
                let receipt: ToolReceipt
                if tools.requiresApproval(name: call.name), approvalByCall[call.id] == nil {
                    // Declined (or expired). Commit a refusal receipt so
                    // the model learns the user said no; never execute.
                    let refusal = ToolReceipt(ok: false, output: "", error: "用户拒绝了这次操作。不要重试同一个写入；可以解释你需要做什么，或询问用户是否更改内容。")
                    onStep(.toolStarted(executionID: executionID, name: call.name))
                    _ = try? await store.commit(InvocationMutations.commit(
                        executionID: executionID, receipt: refusal, artifacts: [], checks: [], now: now()
                    ))
                    onStep(.toolFinished(executionID: executionID, ok: false))
                    onStep(.toolTrace(ToolTrace(
                        id: executionID, name: call.name,
                        summary: Self.approvalSummary(for: call), ok: false,
                        outputPreview: "用户拒绝了此操作", durationMs: nil
                    )))
                    messages.append(.tool(id: call.id, name: call.name, content: encode(refusal)))
                    continue
                }
                do {
                    let claim = try await store.commit(InvocationMutations.claim(executionID: executionID, expectedDigest: digest, resourceBinding: nil, now: Date()))
                    switch claim {
                    case .replay(let json):
                        receipt = decode(json) ?? ToolReceipt(ok: true, output: json)
                    case .claimed(let invocation):
                        guard !_Concurrency.Task.isCancelled else { return .interrupted(reason: "cancelled") }
                        onStep(.toolStarted(executionID: executionID, name: invocation.name))
                        let startedAt = Date()
                        let raw = await tools.execute(name: invocation.name, argumentsJSON: invocation.argumentsJSON)
                        let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                        // Stamp the execution id onto any artifact the tool
                        // produced so the record ties back to this call.
                        let stamped = raw.artifacts.map { a in
                            Artifact(
                                id: a.id, taskID: a.taskID, executionID: executionID, relativePath: a.relativePath,
                                contentDigest: a.contentDigest, format: a.format, version: a.version, byteCount: a.byteCount
                            )
                        }
                        receipt = ToolReceipt(ok: raw.ok, output: raw.output, error: raw.error, artifacts: stamped)
                        _ = try? await store.commit(InvocationMutations.commit(
                            executionID: executionID, receipt: receipt, artifacts: receipt.artifacts, checks: [], now: Date()
                        ))
                        onStep(.toolFinished(executionID: executionID, ok: receipt.ok))
                        let previewSource = receipt.ok ? receipt.output : (receipt.error ?? "执行失败")
                        onStep(.toolTrace(ToolTrace(
                            id: executionID, name: invocation.name,
                            summary: Self.approvalSummary(for: call), ok: receipt.ok,
                            outputPreview: String(previewSource.prefix(300)), durationMs: elapsedMs
                        )))
                    }
                } catch {
                    receipt = ToolReceipt(ok: false, output: "", error: "claim refused: \(error)")
                }
                messages.append(.tool(id: call.id, name: call.name, content: encode(receipt)))
            }
        }
        return .interrupted(reason: "model turn budget exhausted")
    }

    /// One-line summary for the approval dialog: the action plus a safe
    /// preview. Never includes the full payload.
    static func approvalSummary(for call: ToolCallAssembler.AssembledCall) -> String {
        guard let data = call.argumentsJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return call.name
        }
        if call.name == "create_reminder" {
            return ReminderDraft.parse(title: dict["title"] as? String, due: dict["due_at"] as? String)?.summary ?? "提醒时间无效，请重新选择。"
        }
        if call.name == "create_calendar_event" {
            return CalendarEventDraft.parse(
                title: dict["title"] as? String,
                start: dict["start_at"] as? String,
                end: dict["end_at"] as? String,
                location: dict["location"] as? String,
                notes: dict["notes"] as? String,
                isAllDay: (dict["is_all_day"] as? Bool) ?? false
            )?.summary ?? "日程时间无效，请检查起止时间。"
        }
        if call.name == "list_calendar_events" {
            let start = (dict["start_date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let end = (dict["end_date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let days = dict["days"] as? Int
            if let start, let end { return "\(start) 至 \(end)" }
            if let start { return "\(start) 起 \(days ?? 7) 天" }
            if let days { return "未来 \(days) 天日程" }
            return "近期日程"
        }
        if call.name == "find_free_slots" {
            let date = (dict["date"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "今天"
            let days = dict["days"] as? Int ?? 1
            return days == 1 ? "\(date) 空闲时段" : "\(date) 起 \(days) 天空闲时段"
        }
        if call.name == "complete_system_reminder" {
            let title = (dict["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (dict["reminder_id"] as? String) ?? ""
            return "在系统「提醒事项」中勾选完成：\(title)"
        }
        if call.name == "create_todo" {
            let t = (dict["title"] as? String) ?? "待办"
            let due = (dict["due_at"] as? String).flatMap { $0.isEmpty ? nil : "（截止 \($0)）" } ?? ""
            return "新增待办：\(t)\(due)"
        }
        if call.name == "complete_todo" {
            return "完成待办：\((dict["todo_id"] as? String) ?? "")"
        }
        if call.name == "create_artifact" {
            let format = (dict["format"] as? String)?.uppercased() ?? "?"
            let filename = (dict["filename"] as? String) ?? "untitled"
            let content = dict["content"] as? String ?? ""
            let firstLine = content.split(separator: "\n").first.map(String.init) ?? ""
            let preview = firstLine.count > 60 ? String(firstLine.prefix(60)) + "…" : firstLine
            return "写入 \(filename).\(format.lowercased())（\(format)，\(content.count) 字）\n\(preview)"
        }
        if call.name == "create_skill" {
            let name = (dict["name"] as? String) ?? "unnamed"
            let desc = (dict["description"] as? String) ?? ""
            let content = dict["content"] as? String ?? ""
            let preview = desc.count > 70 ? String(desc.prefix(70)) + "…" : desc
            return "技能「\(name)」（\(content.count) 字）\n\(preview)"
        }
        if call.name == "run_skill_script" {
            let script = (dict["script"] as? String) ?? "未知脚本"
            let displayScript: String
            if let colon = script.firstIndex(of: ":") {
                displayScript = String(script[script.index(after: colon)...])
            } else {
                displayScript = script
            }
            let rawArgs = (dict["arguments"] as? [Any])?.map { String(describing: $0) } ?? []
            if rawArgs.isEmpty {
                return "脚本：\(displayScript)"
            }
            let joined = rawArgs.joined(separator: " ")
            let preview = joined.count > 160 ? String(joined.prefix(160)) + "…" : joined
            return "脚本：\(displayScript)\n参数：\(preview)"
        }
        if call.name == "skill" {
            let name = (dict["name"] as? String) ?? ""
            return name.isEmpty ? "加载技能" : "加载技能：\(name)"
        }
        return call.name
    }

    public static func skillName(fromScriptID scriptID: String) -> String? {
        guard let colon = scriptID.firstIndex(of: ":") else { return nil }
        let name = String(scriptID[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func approvalSkillName(for call: ToolCallAssembler.AssembledCall) -> String? {
        guard call.name == "run_skill_script",
              let data = call.argumentsJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let script = dict["script"] as? String else {
            return nil
        }
        return Self.skillName(fromScriptID: script)
    }

    private func wireMessages(systemPrompt: String, history: [Message]) -> [JSONValue] {
        var out: [JSONValue] = []
        if !systemPrompt.isEmpty { out.append(wire(.system(systemPrompt))) }
        for m in history { out.append(wire(m)) }
        return out
    }

    private func wire(_ m: Message) -> JSONValue {
        var dict: [String: JSONValue] = ["role": .string(m.role.rawValue)]
        if let parts = m.parts, !parts.isEmpty {
            let encodedParts: [JSONValue] = parts.map { part in
                switch part {
                case .text(let s):
                    return .object(["type": .string("text"), "text": .string(s)])
                case .imageBase64(let mime, let b64):
                    return .object([
                        "type": .string("image_url"),
                        "image_url": .object([
                            "url": .string("data:\(mime);base64,\(b64)"),
                            "detail": .string("auto"),
                        ]),
                    ])
                }
            }
            dict["content"] = .array(encodedParts)
        } else {
            dict["content"] = .string(m.content)
        }
        if !m.toolCalls.isEmpty {
            dict["tool_calls"] = .array(m.toolCalls.map { call in
                .object([
                    "id": .string(call.id),
                    "type": .string("function"),
                    "function": .object(["name": .string(call.name), "arguments": .string(call.argumentsJSON)]),
                ])
            })
        }
        if let id = m.toolCallID {
            dict["tool_call_id"] = .string(id)
        }
        if let name = m.name {
            dict["name"] = .string(name)
        }
        if !m.thinkingBlocks.isEmpty {
            dict["_anthropic_thinking_blocks"] = .array(m.thinkingBlocks.map { block in
                var obj: [String: JSONValue] = ["type": .string(block.kind.rawValue)]
                if let t = block.thinking { obj["thinking"] = .string(t) }
                if let sig = block.signature { obj["signature"] = .string(sig) }
                if let data = block.data { obj["data"] = .string(data) }
                return .object(obj)
            })
        }
        return .object(dict)
    }

    private func encode(_ receipt: ToolReceipt) -> String {
        guard let data = try? JSONEncoder.tool.encode(receipt) else { return "{\"ok\":false}" }
        return String(decoding: data, as: UTF8.self)
    }

    private func decode(_ json: String) -> ToolReceipt? {
        try? JSONDecoder().decode(ToolReceipt.self, from: Data(json.utf8))
    }
}
