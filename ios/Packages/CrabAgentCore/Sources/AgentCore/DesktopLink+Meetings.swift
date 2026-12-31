import Foundation

// MARK: - Desktop Meeting Assistant Models (`/api/meetings`, aligned with 0.22.5)

public enum DesktopMeetingTemplate: String, CaseIterable, Identifiable, Sendable {
    case general
    case weekly
    case review
    case oneOnOne = "one_on_one"
    case retro

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .general: return "通用会议"
        case .weekly: return "周会同步"
        case .review: return "方案评审"
        case .oneOnOne: return "1v1 沟通"
        case .retro: return "复盘会议"
        }
    }
}

public struct DesktopMeetingActionItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let description: String
    public let assignee: String
    public let deadline: String
    public let priority: String
    public let checked: Bool
    public let taskID: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, description, assignee, deadline, priority, checked
        case taskID = "task_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        assignee = (try? c.decode(String.self, forKey: .assignee)) ?? ""
        deadline = (try? c.decode(String.self, forKey: .deadline)) ?? ""
        priority = (try? c.decode(String.self, forKey: .priority)) ?? "medium"
        checked = (try? c.decode(Bool.self, forKey: .checked)) ?? true
        taskID = try? c.decode(Int.self, forKey: .taskID)
    }

    public init(
        id: String, title: String, description: String = "", assignee: String = "",
        deadline: String = "", priority: String = "medium", checked: Bool = true, taskID: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.assignee = assignee
        self.deadline = deadline
        self.priority = priority
        self.checked = checked
        self.taskID = taskID
    }
}

public struct DesktopMeetingMinutes: Codable, Equatable, Hashable, Sendable {
    public let summary: String
    public let decisions: [String]
    public let actionItems: [DesktopMeetingActionItem]
    public let openQuestions: [String]
    public let highlights: [String]
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case summary, decisions, highlights
        case actionItems = "action_items"
        case openQuestions = "open_questions"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        decisions = (try? c.decode([String].self, forKey: .decisions)) ?? []
        actionItems = (try? c.decode([DesktopMeetingActionItem].self, forKey: .actionItems)) ?? []
        openQuestions = (try? c.decode([String].self, forKey: .openQuestions)) ?? []
        highlights = (try? c.decode([String].self, forKey: .highlights)) ?? []
        updatedAt = try? c.decode(String.self, forKey: .updatedAt)
    }

    public init(
        summary: String = "", decisions: [String] = [], actionItems: [DesktopMeetingActionItem] = [],
        openQuestions: [String] = [], highlights: [String] = [], updatedAt: String? = nil
    ) {
        self.summary = summary
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
        self.highlights = highlights
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        summary.isEmpty && decisions.isEmpty && actionItems.isEmpty && openQuestions.isEmpty && highlights.isEmpty
    }
}

public struct DesktopMeetingNoteLine: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let speaker: String
    public let channel: String
    public let content: String
    public let timestamp: String
    public let tag: String?
    public let source: String?

    enum CodingKeys: String, CodingKey {
        case id, speaker, channel, content, timestamp, tag, source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        speaker = (try? c.decode(String.self, forKey: .speaker)) ?? ""
        channel = (try? c.decode(String.self, forKey: .channel)) ?? "me"
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        timestamp = (try? c.decode(String.self, forKey: .timestamp)) ?? ""
        tag = try? c.decode(String.self, forKey: .tag)
        source = try? c.decode(String.self, forKey: .source)
    }

    public init(
        id: String = UUID().uuidString,
        speaker: String = "我",
        channel: String = "note",
        content: String,
        timestamp: String = "",
        tag: String? = nil,
        source: String? = "mobile"
    ) {
        self.id = id
        self.speaker = speaker
        self.channel = channel
        self.content = content
        self.timestamp = timestamp
        self.tag = tag
        self.source = source
    }
}

public struct DesktopMeeting: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let sessionID: String
    public let workspace: String
    public let title: String
    public let participants: [String]
    public let template: String
    public let status: String
    public let noteCount: Int
    public let hasMinutes: Bool
    public let hasAudio: Bool
    public let durationSeconds: Int
    public let startedAt: String
    public let endedAt: String?
    public let updatedAt: String
    public let notes: [DesktopMeetingNoteLine]
    public let minutes: DesktopMeetingMinutes

    enum CodingKeys: String, CodingKey {
        case id, workspace, title, participants, template, status, notes, minutes
        case sessionID = "session_id"
        case noteCount = "note_count"
        case hasMinutes = "has_minutes"
        case hasAudio = "has_audio"
        case durationSeconds = "duration_seconds"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionID = (try? c.decode(String.self, forKey: .sessionID)) ?? ""
        workspace = (try? c.decode(String.self, forKey: .workspace)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        participants = (try? c.decode([String].self, forKey: .participants)) ?? []
        template = (try? c.decode(String.self, forKey: .template)) ?? "general"
        status = (try? c.decode(String.self, forKey: .status)) ?? "ended"
        noteCount = (try? c.decode(Int.self, forKey: .noteCount)) ?? 0
        hasMinutes = (try? c.decode(Bool.self, forKey: .hasMinutes)) ?? false
        hasAudio = (try? c.decode(Bool.self, forKey: .hasAudio)) ?? false
        durationSeconds = (try? c.decode(Int.self, forKey: .durationSeconds)) ?? 0
        startedAt = (try? c.decode(String.self, forKey: .startedAt)) ?? ""
        endedAt = try? c.decode(String.self, forKey: .endedAt)
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        notes = (try? c.decode([DesktopMeetingNoteLine].self, forKey: .notes)) ?? []
        minutes = (try? c.decode(DesktopMeetingMinutes.self, forKey: .minutes)) ?? DesktopMeetingMinutes()
    }

    public var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "未命名会议" : t
    }

    public var templateDisplayName: String {
        DesktopMeetingTemplate(rawValue: template)?.displayName ?? template
    }

    public var formattedDuration: String? {
        guard durationSeconds > 0 else { return nil }
        let mins = durationSeconds / 60
        let secs = durationSeconds % 60
        if mins >= 60 {
            return String(format: "%d小时%d分", mins / 60, mins % 60)
        }
        return mins > 0 ? "\(mins)分\(secs)秒" : "\(secs)秒"
    }
}

public struct DesktopMeetingListResponse: Codable, Equatable, Sendable {
    public let meetings: [DesktopMeeting]
    public let templates: [String]

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meetings = (try? c.decode([DesktopMeeting].self, forKey: .meetings)) ?? []
        templates = (try? c.decode([String].self, forKey: .templates)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case meetings, templates
    }
}

public struct DesktopMeetingImportResponse: Codable, Equatable, Sendable {
    public let importedCount: Int
    public let meeting: DesktopMeeting

    enum CodingKeys: String, CodingKey {
        case importedCount = "imported_count"
        case meeting
    }
}

public struct DesktopMeetingAnalyzeResponse: Codable, Equatable, Sendable {
    public let minutes: DesktopMeetingMinutes
    public let meeting: DesktopMeeting
}

public struct DesktopMeetingAskResponse: Codable, Equatable, Sendable {
    public let answer: String
}

public struct DesktopMeetingCreateTasksResponse: Codable, Equatable, Sendable {
    public let created: [DesktopTask]
    public let meeting: DesktopMeeting
}

public struct DesktopMeetingMemoryResponse: Codable, Equatable, Sendable {
    public let saved: Int
    public let key: String
}

// MARK: - DesktopLink Meeting Assistant API

extension DesktopLink {
    /// List desktop meetings (`GET /api/meetings`).
    public func fetchMeetings(limit: Int = 50) async throws -> DesktopMeetingListResponse {
        let clamped = max(1, min(200, limit))
        let (data, status) = try await sendGETWithFailover(path: "/api/meetings?limit=\(clamped)", timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingListResponse.self, from: data)
    }

    /// Fetch full meeting details including notes and structured minutes (`GET /api/meetings/{id}`).
    public func fetchMeeting(id: String) async throws -> DesktopMeeting {
        let (data, status) = try await sendGETWithFailover(path: "/api/meetings/\(percentEncode(id))", timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeeting.self, from: data)
    }

    /// Create a new meeting on desktop (`POST /api/meetings`).
    public func createMeeting(
        title: String,
        participants: [String] = [],
        template: String = "general",
        workspace: String = "",
        sessionID: String = ""
    ) async throws -> DesktopMeeting {
        struct Body: Encodable {
            let title: String
            let participants: [String]
            let template: String
            let workspace: String
            let session_id: String
        }
        let body = try JSONEncoder().encode(Body(
            title: title,
            participants: participants,
            template: template,
            workspace: workspace,
            session_id: sessionID
        ))
        let (data, status) = try await sendWithFailover(path: "/api/meetings", method: "POST", body: body, timeout: 15)
        guard status == 200 || status == 201 else { throw mapFailure(status, data) }
        return try decode(DesktopMeeting.self, from: data)
    }

    /// Patch meeting metadata / status / duration / notes (`PATCH /api/meetings/{id}`).
    public func updateMeeting(
        id: String,
        title: String? = nil,
        participants: [String]? = nil,
        template: String? = nil,
        status: String? = nil,
        durationSeconds: Int? = nil,
        asrEngine: String? = nil,
        notes: [DesktopMeetingNoteLine]? = nil
    ) async throws -> DesktopMeeting {
        struct Body: Encodable {
            let title: String?
            let participants: [String]?
            let template: String?
            let status: String?
            let duration_seconds: Int?
            let asr_engine: String?
            let notes: [DesktopMeetingNoteLine]?
        }
        let body = try JSONEncoder().encode(Body(
            title: title,
            participants: participants,
            template: template,
            status: status,
            duration_seconds: durationSeconds,
            asr_engine: asrEngine,
            notes: notes
        ))
        let (data, httpStatus) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))", method: "PATCH", body: body, timeout: 15
        )
        guard httpStatus == 200 else { throw mapFailure(httpStatus, data) }
        return try decode(DesktopMeeting.self, from: data)
    }

    /// Import raw transcript or meeting notes text (`POST /api/meetings/{id}/import`).
    public func importMeetingTranscript(id: String, text: String) async throws -> DesktopMeetingImportResponse {
        struct Body: Encodable { let text: String }
        let body = try JSONEncoder().encode(Body(text: text))
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))/import", method: "POST", body: body, timeout: 20
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingImportResponse.self, from: data)
    }

    /// Trigger LLM synthesis of structured meeting minutes on desktop (`POST /api/meetings/{id}/analyze`).
    public func analyzeMeeting(id: String, mode: String = "full") async throws -> DesktopMeetingAnalyzeResponse {
        struct Body: Encodable { let mode: String }
        let body = try JSONEncoder().encode(Body(mode: mode))
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))/analyze", method: "POST", body: body, timeout: 120
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingAnalyzeResponse.self, from: data)
    }

    /// Ask the meeting copilot a question grounded in transcript & minutes (`POST /api/meetings/{id}/ask`).
    public func askMeetingCopilot(id: String, question: String) async throws -> String {
        struct Body: Encodable { let question: String }
        let body = try JSONEncoder().encode(Body(question: question))
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))/ask", method: "POST", body: body, timeout: 90
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingAskResponse.self, from: data).answer
    }

    /// Convert selected (or all checked) meeting action items into desktop tasks (`POST /api/meetings/{id}/tasks`).
    public func createTasksFromMeeting(id: String, itemIDs: [String]? = nil) async throws -> DesktopMeetingCreateTasksResponse {
        struct Body: Encodable { let item_ids: [String]? }
        let body = try JSONEncoder().encode(Body(item_ids: itemIDs))
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))/tasks", method: "POST", body: body, timeout: 20
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingCreateTasksResponse.self, from: data)
    }

    /// Persist key meeting decisions into desktop memory (`POST /api/meetings/{id}/memories`).
    public func saveMeetingDecisionsToMemory(id: String, decisions: [String]? = nil) async throws -> DesktopMeetingMemoryResponse {
        struct Body: Encodable { let decisions: [String]? }
        let body = try JSONEncoder().encode(Body(decisions: decisions))
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))/memories", method: "POST", body: body, timeout: 20
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMeetingMemoryResponse.self, from: data)
    }

    /// Delete a meeting on desktop (`DELETE /api/meetings/{id}`).
    public func deleteMeeting(id: String) async throws {
        let (data, status) = try await sendWithFailover(
            path: "/api/meetings/\(percentEncode(id))", method: "DELETE", body: nil, timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
    }

    /// End-to-end helper: push a phone meeting transcript to desktop and optionally synthesize structured minutes.
    public func syncPhoneMeeting(
        title: String,
        transcript: String,
        participants: [String] = [],
        template: DesktopMeetingTemplate = .general,
        durationSeconds: Int = 0,
        analyze: Bool = true
    ) async throws -> DesktopMeeting {
        let created = try await createMeeting(
            title: title,
            participants: participants,
            template: template.rawValue
        )
        _ = try await importMeetingTranscript(id: created.id, text: transcript)
        var latest = try await updateMeeting(
            id: created.id,
            status: "ended",
            durationSeconds: max(0, durationSeconds),
            asrEngine: "ios-speech"
        )
        if analyze {
            latest = try await analyzeMeeting(id: created.id, mode: "full").meeting
        }
        return latest
    }
}
