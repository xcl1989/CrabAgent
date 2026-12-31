import Foundation

// MARK: - Session Molt Snapshot & Diff Models (`/api/sessions/{id}/molts`)

public struct DesktopMolt: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let moltID: String
    public let sessionID: String
    public let branchID: String
    public let description: String
    public let method: String
    public let fileCount: Int
    public let workspace: String
    public let createdAt: String?

    public var id: String { moltID }

    enum CodingKeys: String, CodingKey {
        case description, method, workspace
        case moltID = "molt_id"
        case sessionID = "session_id"
        case branchID = "branch_id"
        case fileCount = "file_count"
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        moltID = try c.decode(String.self, forKey: .moltID)
        sessionID = (try? c.decode(String.self, forKey: .sessionID)) ?? ""
        branchID = (try? c.decode(String.self, forKey: .branchID)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        method = (try? c.decode(String.self, forKey: .method)) ?? ""
        fileCount = (try? c.decode(Int.self, forKey: .fileCount)) ?? 0
        workspace = (try? c.decode(String.self, forKey: .workspace)) ?? ""
        createdAt = try? c.decode(String.self, forKey: .createdAt)
    }

    public var displayTitle: String {
        let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? "快照 \(moltID.prefix(8))" : d
    }
}

public struct DesktopFileDiff: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let file: String
    public let diff: String
    public var id: String { file }
}

public struct DesktopMoltDiffResponse: Codable, Equatable, Sendable {
    public let moltID: String
    public let diffs: [DesktopFileDiff]

    enum CodingKeys: String, CodingKey {
        case diffs
        case moltID = "molt_id"
    }
}

public struct DesktopMoltRollbackResponse: Codable, Equatable, Sendable {
    public let moltID: String
    public let restored: Int
    public let files: [String]

    enum CodingKeys: String, CodingKey {
        case restored, files
        case moltID = "molt_id"
    }
}

// MARK: - Task Run Changes & Recovery Models (`/api/tasks/{id}/runs/{run_id}/changes|rollback`)

public struct DesktopRunFileChange: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let file: String
    public let moltID: String
    public let status: String // "modified" | "created" | "unchanged"
    public let changed: Bool

    public var id: String { "\(moltID):\(file)" }

    enum CodingKeys: String, CodingKey {
        case file, status, changed
        case moltID = "molt_id"
    }
}

public struct DesktopRunChangesResponse: Codable, Equatable, Sendable {
    public let runID: Int
    public let taskID: Int
    public let status: String
    public let moltCount: Int
    public let changes: [DesktopRunFileChange]

    enum CodingKeys: String, CodingKey {
        case status, changes
        case runID = "run_id"
        case taskID = "task_id"
        case moltCount = "molt_count"
    }
}

public struct DesktopRollbackConflict: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let file: String
    public let reason: String
    public var id: String { file }
}

public struct DesktopRunRollbackResponse: Codable, Equatable, Sendable {
    public let status: String // "ok" | "conflict" | "unchanged" | "no_recovery_point"
    public let restored: [String]
    public let conflicts: [DesktopRollbackConflict]
    public let skippedUnchanged: Int
    public let forced: Bool

    enum CodingKeys: String, CodingKey {
        case status, restored, conflicts, forced
        case skippedUnchanged = "skipped_unchanged"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? c.decode(String.self, forKey: .status)) ?? "ok"
        restored = (try? c.decode([String].self, forKey: .restored)) ?? []
        conflicts = (try? c.decode([DesktopRollbackConflict].self, forKey: .conflicts)) ?? []
        skippedUnchanged = (try? c.decode(Int.self, forKey: .skippedUnchanged)) ?? 0
        forced = (try? c.decode(Bool.self, forKey: .forced)) ?? false
    }
}

// MARK: - DesktopLink Molt & Run Recovery API

extension DesktopLink {
    /// List per-turn Molt snapshots for a desktop session (`GET /api/sessions/{id}/molts`).
    public func fetchSessionMolts(sessionID: String) async throws -> [DesktopMolt] {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/sessions/\(percentEncode(sessionID))/molts", timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopMolt].self, from: data)
    }

    /// Fetch unified diffs between a Molt snapshot and current workspace files (`GET /api/sessions/{id}/molts/{molt_id}/diff`).
    public func fetchMoltDiff(sessionID: String, moltID: String) async throws -> DesktopMoltDiffResponse {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/sessions/\(percentEncode(sessionID))/molts/\(percentEncode(moltID))/diff", timeout: 20
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMoltDiffResponse.self, from: data)
    }

    /// Restore files protected by a session Molt snapshot (`POST /api/sessions/{id}/molts/{molt_id}/rollback`).
    public func rollbackMolt(sessionID: String, moltID: String) async throws -> DesktopMoltRollbackResponse {
        let (data, status) = try await sendWithFailover(
            path: "/api/sessions/\(percentEncode(sessionID))/molts/\(percentEncode(moltID))/rollback",
            method: "POST",
            body: nil,
            timeout: 30
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopMoltRollbackResponse.self, from: data)
    }

    /// Inspect file-level changes protected by a task run's recovery points (`GET /api/tasks/{id}/runs/{run_id}/changes`).
    public func fetchRunChanges(taskID: Int, runID: Int) async throws -> DesktopRunChangesResponse {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/tasks/\(taskID)/runs/\(runID)/changes", timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopRunChangesResponse.self, from: data)
    }

    /// Undo one task run by restoring its pre-run snapshots (`POST /api/tasks/{id}/runs/{run_id}/rollback`).
    /// On HTTP 409 conflict, decodes the structured conflict detail instead of throwing an opaque error.
    public func rollbackRun(taskID: Int, runID: Int, force: Bool = false) async throws -> DesktopRunRollbackResponse {
        struct Body: Encodable { let force: Bool }
        let body = try JSONEncoder().encode(Body(force: force))
        let (data, status) = try await sendWithFailover(
            path: "/api/tasks/\(taskID)/runs/\(runID)/rollback",
            method: "POST",
            body: body,
            timeout: 30
        )
        if status == 200 {
            return try decode(DesktopRunRollbackResponse.self, from: data)
        }
        if status == 409 {
            struct ConflictWrapper: Decodable { let detail: DesktopRunRollbackResponse }
            if let wrapped = try? JSONDecoder().decode(ConflictWrapper.self, from: data) {
                return wrapped.detail
            }
        }
        throw mapFailure(status, data)
    }
}
