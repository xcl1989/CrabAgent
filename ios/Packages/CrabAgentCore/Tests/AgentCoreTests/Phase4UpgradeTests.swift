import AgentCore
import ContextLayer
import Foundation
import Testing
import WorkStore

@Suite("Phase 4 SQLite v2, FTS5, and memory sync tests")
struct Phase4UpgradeTests {
    @Test("SQLiteWorkStore v2 normalized tables support FTS5 Chinese & English search and persist across reopen")
    func sqliteV2NormalizedAndFTS5() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crab-v2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("work.sqlite").path

        let store = try SQLiteWorkStore(path: path)
        let conv = try await store.commit(ConversationMutations.create(title: "Q1 预算评审", now: .now))
        _ = try await store.commit(ConversationMutations.append(conversationID: conv.id, messages: [
            ConversationMessage(conversationID: conv.id, seq: 0, role: .user, content: "张总提到下季度研发预算大约 200 万"),
        ], now: .now))
        let note = try await store.commit(NoteMutations.create(Note(
            title: "Antigravity 接入笔记", body: "ACP 协议需要检查 session resume 与权限确认", tags: ["ACP"], source: .voice
        )))

        // FTS5 Chinese bigram match
        let cnHits = try await store.searchFTS("研发预算")
        #expect(cnHits.contains { $0.kind == "conversation" && $0.entityID == conv.id })

        // FTS5 English + Chinese mixed match
        let mixedHits = try await store.searchFTS("Antigravity 权限")
        #expect(mixedHits.contains { $0.kind == "note" && $0.entityID == note.id })

        let stats = try await store.storageStats()
        #expect(stats.schemaVersion == 2)
        #expect(stats.conversations == 1)
        #expect(stats.messages == 1)
        #expect(stats.notes == 1)
        #expect(stats.ftsRows >= 2)

        // Reopen from disk and verify normalized data + FTS survive intact.
        let reopened = try SQLiteWorkStore(path: path)
        let reopenedHits = try await reopened.searchFTS("ACP")
        #expect(reopenedHits.contains { $0.entityID == note.id })
        try await reopened.rebuildFTS()
        let afterRebuild = try await reopened.searchFTS("200")
        #expect(afterRebuild.contains { $0.entityID == conv.id })
    }

    @Test("MemorySyncService only pushes opted-in non-sensitive memories and routes conflicts to pending inbox")
    func memorySyncPrivacyAndConflictHandling() async throws {
        let store = MemoryStore()
        let shared = Memory(
            layer: .profile, key: "role", content: "我是客户端架构师",
            confidence: .asserted, source: .userEdit, sourceRef: "u1",
            allowsModelSend: true, syncScope: .sharedWithDesktop
        )
        let deviceOnly = Memory(
            layer: .profile, key: "local", content: "本机独享笔记",
            confidence: .asserted, source: .userEdit, sourceRef: "u2",
            allowsModelSend: true, syncScope: .deviceOnly
        )
        let sensitive = Memory(
            layer: .profile, key: "card", content: "我的银行卡密码 8888",
            confidence: .asserted, source: .userEdit, sourceRef: "u3",
            allowsModelSend: true, syncScope: .sharedWithDesktop
        )
        _ = await store.load([shared, deviceOnly, sensitive])

        // Verify store refuses enabling sync on sensitive memories too.
        let denied = await store.setSyncScope(id: sensitive.id, .sharedWithDesktop)
        #expect(!denied)

        final class KeysBox: @unchecked Sendable {
            var keys: [String] = []
        }
        let sentBox = KeysBox()
        let report = try await MemorySyncService().sync(memories: store, since: nil) { req in
            sentBox.keys = req.upserts.map(\.key)
            return DesktopMemorySyncResponse(
                serverTime: "2026-12-05T12:00:00Z",
                syncedIDs: [shared.id.uuidString: 101],
                remoteUpdates: [
                    .init(id: 202, key: "pref_style", category: "preference", content: "桌面端偏好：先给结论", updatedAt: "2026-12-05T11:50:00Z"),
                ],
                conflicts: [
                    .init(clientID: shared.id.uuidString, key: "role", desktopID: 101, desktopContent: "桌面端记录：我是全栈工程师", desktopUpdatedAt: "2026-12-05T11:55:00Z"),
                ]
            )
        }

        // Only `role` (opted-in + non-sensitive) left the phone.
        #expect(sentBox.keys == ["role"])
        #expect(report.pushed == 1)
        #expect(report.pulled == 1)
        #expect(report.conflicts == 1)

        let all = await store.all()
        #expect(all.contains { $0.key == "pref_style" && $0.confidence == .asserted && $0.syncScope == .sharedWithDesktop })
        #expect(all.contains { $0.key == "role" && $0.confidence == .pending && $0.content.contains("全栈工程师") })
    }
}
