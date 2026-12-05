import ContextLayer
import Foundation

// MARK: - Wire models for POST /api/memory/sync (upgrade design Phase 4.2)

public struct MobileMemoryUpsertPayload: Codable, Sendable, Equatable {
    public let clientID: String
    public let layer: String
    public let key: String
    public let content: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case layer, key, content
        case clientID = "client_id"
        case updatedAt = "updated_at"
    }
}

public struct DesktopMemorySyncRequest: Codable, Sendable, Equatable {
    public let since: String?
    public let upserts: [MobileMemoryUpsertPayload]
    public let deletedKeys: [String]

    enum CodingKeys: String, CodingKey {
        case since, upserts
        case deletedKeys = "deleted_keys"
    }
}

public struct DesktopMemoryRemoteItem: Codable, Sendable, Equatable {
    public let id: Int
    public let key: String
    public let category: String
    public let content: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, key, category, content
        case updatedAt = "updated_at"
    }

    public init(id: Int, key: String, category: String, content: String, updatedAt: String) {
        self.id = id
        self.key = key
        self.category = category
        self.content = content
        self.updatedAt = updatedAt
    }
}

public struct DesktopMemorySyncConflict: Codable, Sendable, Equatable {
    public let clientID: String
    public let key: String
    public let desktopID: Int
    public let desktopContent: String
    public let desktopUpdatedAt: String

    enum CodingKeys: String, CodingKey {
        case key
        case clientID = "client_id"
        case desktopID = "desktop_id"
        case desktopContent = "desktop_content"
        case desktopUpdatedAt = "desktop_updated_at"
    }

    public init(clientID: String, key: String, desktopID: Int, desktopContent: String, desktopUpdatedAt: String) {
        self.clientID = clientID
        self.key = key
        self.desktopID = desktopID
        self.desktopContent = desktopContent
        self.desktopUpdatedAt = desktopUpdatedAt
    }
}

public struct DesktopMemorySyncResponse: Codable, Sendable, Equatable {
    public let serverTime: String
    public let syncedIDs: [String: Int]
    public let remoteUpdates: [DesktopMemoryRemoteItem]
    public let conflicts: [DesktopMemorySyncConflict]

    enum CodingKeys: String, CodingKey {
        case conflicts
        case serverTime = "server_time"
        case syncedIDs = "synced_ids"
        case remoteUpdates = "remote_updates"
    }

    public init(
        serverTime: String,
        syncedIDs: [String: Int] = [:],
        remoteUpdates: [DesktopMemoryRemoteItem] = [],
        conflicts: [DesktopMemorySyncConflict] = []
    ) {
        self.serverTime = serverTime
        self.syncedIDs = syncedIDs
        self.remoteUpdates = remoteUpdates
        self.conflicts = conflicts
    }
}

extension DesktopLink {
    public func syncMemories(_ payload: DesktopMemorySyncRequest) async throws -> DesktopMemorySyncResponse {
        guard let cfg = config else { throw DesktopLinkError.notPaired }
        let body = try JSONEncoder().encode(payload)
        let req = try makeSyncRequest(path: "/api/memory/sync", body: body, base: cfg.serverURL, token: cfg.token)
        let (data, status) = try await sendRaw(req)
        guard status == 200 else { throw DesktopLinkError.http(status, "记忆同步失败") }
        return try JSONDecoder().decode(DesktopMemorySyncResponse.self, from: data)
    }

    private func makeSyncRequest(path: String, body: Data, base: URL, token: String) throws -> URLRequest {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw DesktopLinkError.invalidResponse
        }
        let prefix = (comps.path.isEmpty || comps.path == "/") ? "" : comps.path
        comps.path = prefix + path
        guard let url = comps.url else { throw DesktopLinkError.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = body
        return req
    }
}

/// Bidirectional Tailscale memory sync (upgrade design Phase 4.2).
///
/// Only entries explicitly opted into `.sharedWithDesktop` that also pass
/// `ContextRenderer.maySend` ever leave the device. Conflicts land in the
/// pending inbox so desktop never silently overwrites phone memory.
public struct MemorySyncService: Sendable {
    public struct Report: Sendable, Equatable {
        public var pushed: Int = 0
        public var pulled: Int = 0
        public var conflicts: Int = 0
        public var serverTime: String = ""
    }

    public init() {}

    public func sync(
        memories: MemoryStore,
        since: String?,
        perform: @Sendable (DesktopMemorySyncRequest) async throws -> DesktopMemorySyncResponse
    ) async throws -> Report {
        let all = await memories.all()
        let eligible = all.filter {
            !$0.archived
                && $0.confidence == .asserted
                && $0.syncScope == .sharedWithDesktop
                && ContextRenderer.maySend($0)
        }
        let iso = ISO8601DateFormatter()
        let upserts = eligible.map { m in
            MobileMemoryUpsertPayload(
                clientID: m.id.uuidString,
                layer: m.layer.rawValue,
                key: m.key,
                content: m.content,
                updatedAt: iso.string(from: m.lastConfirmedAt ?? m.validFrom)
            )
        }

        let response = try await perform(DesktopMemorySyncRequest(
            since: since, upserts: upserts, deletedKeys: []
        ))

        var report = Report(serverTime: response.serverTime)
        let now = Date()
        for (clientID, remoteID) in response.syncedIDs {
            if let uuid = UUID(uuidString: clientID) {
                _ = await memories.markSynced(id: uuid, remoteID: remoteID, at: now)
                report.pushed += 1
            }
        }

        // Pull non-conflicting remote global memories from Mac.
        for remote in response.remoteUpdates {
            guard !MemoryWriter.sensitivePatterns.contains(where: { remote.content.localizedCaseInsensitiveContains($0) }) else {
                continue
            }
            let layer = MemoryLayer(rawValue: remote.category) ?? .profile
            let incoming = Memory(
                layer: layer, key: remote.key, content: remote.content,
                confidence: .asserted, source: .userEdit, sourceRef: "desktop-sync:\(remote.id)",
                now: now, sensitivity: .normal, allowsModelSend: true,
                syncScope: .sharedWithDesktop, remoteMemoryID: remote.id, lastSyncedAt: now
            )
            if await memories.write(incoming, userRequestedSensitive: false, now: now) != nil {
                report.pulled += 1
            }
        }

        // Conflicts go to pending inbox for user arbitration.
        for conflict in response.conflicts {
            let pending = Memory(
                layer: .profile, key: conflict.key, content: conflict.desktopContent,
                confidence: .pending, source: .conversation,
                sourceRef: "来自 Mac 的更新 (#\(conflict.desktopID))",
                now: now, sensitivity: .normal, allowsModelSend: true,
                syncScope: .sharedWithDesktop, remoteMemoryID: conflict.desktopID, lastSyncedAt: now
            )
            _ = await memories.apply(.conflictPending(pending))
            report.conflicts += 1
        }
        return report
    }
}
