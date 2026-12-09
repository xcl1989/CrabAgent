import Foundation
import GRDB

/// Normalized row returned by SQLite FTS5 full-text search (upgrade design Phase 4.1).
public struct FTSSearchRow: Sendable, Equatable {
    public let kind: String          // "conversation" | "note" | "document" | "artifact"
    public let entityID: String
    public let conversationID: String?
    public let title: String
    public let snippet: String?
    public let tags: [String]
    public let date: Date
}

/// Disk & row statistics surfaced in Settings → 诊断与存储 (Phase 4.3).
public struct WorkStorageStats: Sendable, Equatable {
    public let schemaVersion: Int
    public let conversations: Int
    public let messages: Int
    public let todos: Int
    public let notes: Int
    public let documents: Int
    public let artifacts: Int
    public let ftsRows: Int
}

/// SQLite-backed `WorkStoreProtocol` with identical semantics to
/// `InMemoryWorkStore`.
///
/// Phase 4.1 evolution:
/// - Migration `v1_create_work_state` keeps backwards compatibility with P1/P2/P3
///   single-blob databases.
/// - Migration `v2_normalized_tables_and_fts` splits `WorkState` into dedicated
///   entity tables (`conversations`, `messages`, `imported_documents`, `todos`,
///   `notes`, `tasks`, `runs`, `tool_invocations`, `task_requests`, `artifacts`,
///   `checks`, `usage_records`, `kv_meta`) plus an FTS5 virtual table `search_fts`
///   with CJK bigram tokenisation.
/// - Every `commit` runs inside a single GRDB write transaction and writes only
///   the dirty rows changed by that mutation (zero whole-DB JSON rewrite).
public final class SQLiteWorkStore: WorkStoreProtocol, @unchecked Sendable {
    private let queue: DatabaseQueue
    private let events: WorkEventLog
    private let writeQueue = DispatchQueue(label: "com.crabagent.workstore.write", qos: .userInitiated)
    private let cacheLock = NSLock()
    private var cachedState: WorkState
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(path: String, inMemory: Bool = false) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        if !inMemory {
            config.prepareDatabase { db in
                try db.execute(sql: "PRAGMA journal_mode = WAL")
            }
        }
        if inMemory {
            queue = try DatabaseQueue(configuration: config)
        } else {
            queue = try DatabaseQueue(path: path, configuration: config)
        }
        events = WorkEventLog()
        cachedState = WorkState()
        try migrator.migrate(queue)
        let decoder = self.decoder
        cachedState = try queue.read { db in
            try SQLiteWorkStore.loadNormalized(db, decoder: decoder)
        }
    }

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_create_work_state") { db in
            try db.create(table: "work_state") { t in
                t.column("id", .integer).primaryKey()
                t.column("payload", .text).notNull()
                t.column("event_seq", .integer).notNull()
                t.column("updated_at", .datetime).notNull()
            }
        }

        migrator.registerMigration("v2_normalized_tables_and_fts") { db in
            try db.create(table: "kv_meta", ifNotExists: true) { t in
                t.column("key", .text).primaryKey()
                t.column("payload", .blob).notNull()
            }
            for table in Self.entityTables {
                try db.create(table: table, ifNotExists: true) { t in
                    t.column("id", .text).primaryKey()
                    t.column("payload", .blob).notNull()
                    t.column("updated_at", .double).notNull()
                }
            }
            try db.create(table: "messages", ifNotExists: true) { t in
                t.column("conversation_id", .text).notNull()
                t.column("seq", .integer).notNull()
                t.column("payload", .blob).notNull()
                t.primaryKey(["conversation_id", "seq"])
            }
            try db.create(index: "idx_messages_conv", on: "messages", columns: ["conversation_id", "seq"], ifNotExists: true)

            try db.execute(sql: """
                CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(
                    kind UNINDEXED,
                    entity_id UNINDEXED,
                    conversation_id UNINDEXED,
                    title UNINDEXED,
                    snippet UNINDEXED,
                    tags_json UNINDEXED,
                    date_ts UNINDEXED,
                    search_text,
                    tokenize = 'unicode61'
                )
            """)

            // Migrate any legacy P1/P2/P3 single-blob row atomically into v2 tables.
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601

            let initial: WorkState
            if let row = try Row.fetchOne(db, sql: "SELECT payload FROM work_state WHERE id = 1") {
                let data: Data = row["payload"]
                initial = try decoder.decode(WorkState.self, from: data)
            } else {
                initial = WorkState()
            }
            try SQLiteWorkStore.writeDiff(from: nil, to: initial, in: db, encoder: encoder)
            try SQLiteWorkStore.rebuildFTSSync(state: initial, in: db)
        }

        return migrator
    }

    private static let entityTables = [
        "tasks", "runs", "tool_invocations", "task_requests", "artifacts",
        "checks", "conversations", "imported_documents", "todos", "notes", "usage_records",
    ]

    private func snapshotCachedState() -> WorkState {
        cacheLock.lock()
        let copy = cachedState
        cacheLock.unlock()
        return copy
    }

    public func read<T: Sendable>(_ body: @escaping @Sendable (WorkState) throws -> T) async throws -> T {
        let state = snapshotCachedState()
        return try body(state)
    }

    public func commit<T: Sendable>(_ mutation: WorkMutation<T>) async throws -> T {
        let (result, seq) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(T, UInt64), Error>) in
            writeQueue.async { [self] in
                do {
                    let before = snapshotCachedState()
                    var after = before
                    let result = try mutation.apply(&after)
                    after.eventSeq &+= 1
                    try queue.write { db in
                        try SQLiteWorkStore.writeDiff(from: before, to: after, in: db, encoder: encoder)
                        try SQLiteWorkStore.syncFTSDiff(from: before, to: after, in: db)
                    }
                    cacheLock.lock()
                    cachedState = after
                    cacheLock.unlock()
                    continuation.resume(returning: (result, after.eventSeq))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        await events.append(WorkEvent(seq: seq, type: mutation.type))
        return result
    }

    /// Exposed for the UI timeline, mirroring `InMemoryWorkStore.events`.
    public func eventLog() -> WorkEventLog { events }

    /// Fast FTS5 query across conversations, notes, documents, and artifacts.
    public func searchFTS(_ query: String, limit: Int = 30) async throws -> [FTSSearchRow] {
        let ftsQuery = Self.buildFTSQuery(query)
        guard !ftsQuery.isEmpty else { return [] }
        let queue = self.queue
        return try await _Concurrency.Task.detached(priority: .userInitiated) {
            try await queue.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT kind, entity_id, conversation_id, title, snippet, tags_json, date_ts
                    FROM search_fts
                    WHERE search_fts MATCH ?
                    ORDER BY date_ts DESC
                    LIMIT ?
                """, arguments: [ftsQuery, limit])
                return rows.map { row in
                    let tagsRaw: String = row["tags_json"] ?? "[]"
                    let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsRaw.utf8))) ?? []
                    let convID: String = row["conversation_id"] ?? ""
                    let snip: String = row["snippet"] ?? ""
                    return FTSSearchRow(
                        kind: row["kind"],
                        entityID: row["entity_id"],
                        conversationID: convID.isEmpty ? nil : convID,
                        title: row["title"],
                        snippet: snip.isEmpty ? nil : snip,
                        tags: tags,
                        date: Date(timeIntervalSince1970: row["date_ts"])
                    )
                }
            }
        }.value
    }

    /// Rebuild the entire FTS5 index from normalized tables (for Diagnostics).
    public func rebuildFTS() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [self] in
                do {
                    let state = snapshotCachedState()
                    try queue.write { db in
                        try SQLiteWorkStore.rebuildFTSSync(state: state, in: db)
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func storageStats() async throws -> WorkStorageStats {
        let queue = self.queue
        return try await _Concurrency.Task.detached(priority: .userInitiated) {
            try await queue.read { db in
                func count(_ table: String) throws -> Int {
                    try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? 0
                }
                return WorkStorageStats(
                    schemaVersion: 2,
                    conversations: try count("conversations"),
                    messages: try count("messages"),
                    todos: try count("todos"),
                    notes: try count("notes"),
                    documents: try count("imported_documents"),
                    artifacts: try count("artifacts"),
                    ftsRows: try count("search_fts")
                )
            }
        }.value
    }

    // MARK: - Normalized load / incremental diff write

    private struct MetaBlob: Codable {
        var eventSeq: UInt64
        var artifactVersions: [String: Int]
        var consumedApprovals: Set<String>
        var resumedFrom: [String: String]
        var messageSeq: [String: UInt64]
    }

    private static func loadNormalized(_ db: Database, decoder: JSONDecoder) throws -> WorkState {
        var state = WorkState()

        if let metaData = try Data.fetchOne(db, sql: "SELECT payload FROM kv_meta WHERE key = 'meta'"),
           let meta = try? decoder.decode(MetaBlob.self, from: metaData) {
            state.eventSeq = meta.eventSeq
            state.artifactVersions = meta.artifactVersions
            state.consumedApprovals = meta.consumedApprovals
            state.resumedFrom = meta.resumedFrom
            state.messageSeq = meta.messageSeq
        }

        func loadMap<V: Decodable>(_ table: String, as type: V.Type) throws -> [String: V] {
            var out: [String: V] = [:]
            let rows = try Row.fetchAll(db, sql: "SELECT id, payload FROM \(table)")
            for row in rows {
                let id: String = row["id"]
                let data: Data = row["payload"]
                out[id] = try decoder.decode(V.self, from: data)
            }
            return out
        }

        state.tasks = try loadMap("tasks", as: Task.self)
        state.runs = try loadMap("runs", as: Run.self)
        state.invocations = try loadMap("tool_invocations", as: ToolInvocation.self)
        state.requests = try loadMap("task_requests", as: TaskRequest.self)
        state.artifacts = try loadMap("artifacts", as: Artifact.self)
        state.checks = try loadMap("checks", as: Check.self)
        state.conversations = try loadMap("conversations", as: Conversation.self)
        state.importedDocuments = try loadMap("imported_documents", as: ImportedDocument.self)
        state.todos = try loadMap("todos", as: Todo.self)
        state.notes = try loadMap("notes", as: Note.self)
        state.usageRecords = try loadMap("usage_records", as: UsageRecord.self)

        let msgRows = try Row.fetchAll(db, sql: "SELECT conversation_id, payload FROM messages ORDER BY conversation_id, seq ASC")
        for row in msgRows {
            let cid: String = row["conversation_id"]
            let data: Data = row["payload"]
            let msg = try decoder.decode(ConversationMessage.self, from: data)
            state.messages[cid, default: []].append(msg)
        }
        return state
    }

    private static func writeDiff(from before: WorkState?, to after: WorkState, in db: Database, encoder: JSONEncoder) throws {
        let now = Date().timeIntervalSince1970

        func syncMap<V: Encodable & Equatable>(_ table: String, old: [String: V]?, new: [String: V]) throws {
            let oldMap = old ?? [:]
            for key in oldMap.keys where new[key] == nil {
                try db.execute(sql: "DELETE FROM \(table) WHERE id = ?", arguments: [key])
            }
            for (key, value) in new {
                if old != nil, oldMap[key] == value { continue }
                let payload = try encoder.encode(value)
                try db.execute(sql: """
                    INSERT INTO \(table) (id, payload, updated_at) VALUES (?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at
                """, arguments: [key, payload, now])
            }
        }

        try syncMap("tasks", old: before?.tasks, new: after.tasks)
        try syncMap("runs", old: before?.runs, new: after.runs)
        try syncMap("tool_invocations", old: before?.invocations, new: after.invocations)
        try syncMap("task_requests", old: before?.requests, new: after.requests)
        try syncMap("artifacts", old: before?.artifacts, new: after.artifacts)
        try syncMap("checks", old: before?.checks, new: after.checks)
        try syncMap("conversations", old: before?.conversations, new: after.conversations)
        try syncMap("imported_documents", old: before?.importedDocuments, new: after.importedDocuments)
        try syncMap("todos", old: before?.todos, new: after.todos)
        try syncMap("notes", old: before?.notes, new: after.notes)
        try syncMap("usage_records", old: before?.usageRecords, new: after.usageRecords)

        // Messages: incremental per conversation
        let oldMsgs = before?.messages ?? [:]
        for cid in oldMsgs.keys where after.messages[cid] == nil {
            try db.execute(sql: "DELETE FROM messages WHERE conversation_id = ?", arguments: [cid])
        }
        for (cid, newList) in after.messages {
            let oldList = oldMsgs[cid] ?? []
            if before != nil, oldList == newList { continue }
            if newList.count >= oldList.count, Array(newList.prefix(oldList.count)) == oldList {
                // Fast append-only path (99% of writes).
                for msg in newList.dropFirst(oldList.count) {
                    let payload = try encoder.encode(msg)
                    try db.execute(sql: """
                        INSERT INTO messages (conversation_id, seq, payload) VALUES (?, ?, ?)
                        ON CONFLICT(conversation_id, seq) DO UPDATE SET payload = excluded.payload
                    """, arguments: [cid, Int64(msg.seq), payload])
                }
            } else {
                try db.execute(sql: "DELETE FROM messages WHERE conversation_id = ?", arguments: [cid])
                for msg in newList {
                    let payload = try encoder.encode(msg)
                    try db.execute(sql: "INSERT INTO messages (conversation_id, seq, payload) VALUES (?, ?, ?)",
                                   arguments: [cid, Int64(msg.seq), payload])
                }
            }
        }

        let meta = MetaBlob(
            eventSeq: after.eventSeq,
            artifactVersions: after.artifactVersions,
            consumedApprovals: after.consumedApprovals,
            resumedFrom: after.resumedFrom,
            messageSeq: after.messageSeq
        )
        let metaData = try encoder.encode(meta)
        try db.execute(sql: """
            INSERT INTO kv_meta (key, payload) VALUES ('meta', ?)
            ON CONFLICT(key) DO UPDATE SET payload = excluded.payload
        """, arguments: [metaData])
    }

    // MARK: - FTS5 indexing (with CJK bigram expansion)

    private static func rebuildFTSSync(state: WorkState, in db: Database) throws {
        try db.execute(sql: "DELETE FROM search_fts")
        for conv in state.conversations.values {
            try upsertFTSConversation(conv, messages: state.messages[conv.id] ?? [], in: db)
        }
        for note in state.notes.values {
            try upsertFTSNote(note, in: db)
        }
        for doc in state.importedDocuments.values {
            try upsertFTSDocument(doc, in: db)
        }
        for art in state.artifacts.values {
            try upsertFTSArtifact(art, state: state, in: db)
        }
    }

    private static func syncFTSDiff(from before: WorkState, to after: WorkState, in db: Database) throws {
        // Conversations (changed metadata or messages)
        for cid in before.conversations.keys where after.conversations[cid] == nil {
            try deleteFTS(kind: "conversation", entityID: cid, in: db)
        }
        for (cid, conv) in after.conversations {
            if before.conversations[cid] != conv || before.messages[cid] != after.messages[cid] {
                try upsertFTSConversation(conv, messages: after.messages[cid] ?? [], in: db)
            }
        }
        // Notes
        for nid in before.notes.keys where after.notes[nid] == nil {
            try deleteFTS(kind: "note", entityID: nid, in: db)
        }
        for (nid, note) in after.notes where before.notes[nid] != note {
            try upsertFTSNote(note, in: db)
        }
        // Imported documents
        for did in before.importedDocuments.keys where after.importedDocuments[did] == nil {
            try deleteFTS(kind: "document", entityID: did, in: db)
        }
        for (did, doc) in after.importedDocuments where before.importedDocuments[did] != doc {
            try upsertFTSDocument(doc, in: db)
        }
        // Artifacts
        for aid in before.artifacts.keys where after.artifacts[aid] == nil {
            try deleteFTS(kind: "artifact", entityID: aid, in: db)
        }
        for (aid, art) in after.artifacts where before.artifacts[aid] != art {
            try upsertFTSArtifact(art, state: after, in: db)
        }
    }

    private static func deleteFTS(kind: String, entityID: String, in db: Database) throws {
        try db.execute(sql: "DELETE FROM search_fts WHERE kind = ? AND entity_id = ?", arguments: [kind, entityID])
    }

    private static func insertFTS(
        kind: String, entityID: String, conversationID: String?, title: String,
        snippet: String?, tags: [String], date: Date, rawText: String, in db: Database
    ) throws {
        try deleteFTS(kind: kind, entityID: entityID, in: db)
        let tagsJSON = (try? String(decoding: JSONEncoder().encode(tags), as: UTF8.self)) ?? "[]"
        try db.execute(sql: """
            INSERT INTO search_fts (kind, entity_id, conversation_id, title, snippet, tags_json, date_ts, search_text)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """, arguments: [
            kind, entityID, conversationID ?? "", title, snippet ?? "",
            tagsJSON, date.timeIntervalSince1970, tokenizeForFTS(rawText),
        ])
    }

    private static func upsertFTSConversation(_ conv: Conversation, messages: [ConversationMessage], in db: Database) throws {
        let joined = ([conv.title, conv.summary ?? ""] + conv.tags + messages.map(\.content)).joined(separator: " ")
        let snippet = conv.summary ?? messages.first(where: { $0.role == .user })?.content.prefix(80).description
        try insertFTS(
            kind: "conversation", entityID: conv.id, conversationID: conv.id,
            title: conv.title, snippet: snippet, tags: conv.tags,
            date: conv.lastActiveAt, rawText: joined, in: db
        )
    }

    private static func upsertFTSNote(_ note: Note, in db: Database) throws {
        let joined = ([note.title, note.body] + note.tags + note.people).joined(separator: " ")
        let snippet = note.body.split(separator: "\n", maxSplits: 1).first.map(String.init)
        try insertFTS(
            kind: "note", entityID: note.id, conversationID: note.conversationID,
            title: note.title, snippet: snippet, tags: note.tags,
            date: note.updatedAt, rawText: joined, in: db
        )
    }

    private static func upsertFTSDocument(_ doc: ImportedDocument, in db: Database) throws {
        let joined = [doc.displayName, doc.autoSummary ?? ""].joined(separator: " ")
        let snippet = doc.autoSummary?.split(separator: "\n", maxSplits: 1).first.map(String.init)
        try insertFTS(
            kind: "document", entityID: doc.id, conversationID: doc.conversationID,
            title: doc.displayName, snippet: snippet, tags: [],
            date: doc.importedAt, rawText: joined, in: db
        )
    }

    private static func upsertFTSArtifact(_ art: Artifact, state: WorkState, in db: Database) throws {
        let owner = state.tasks[art.taskID]?.conversationID
        let ownerConv = owner.flatMap { state.conversations[$0] }
        let name = (art.relativePath as NSString).lastPathComponent
        let joined = [name, ownerConv?.title ?? "", ownerConv?.summary ?? ""].joined(separator: " ")
        try insertFTS(
            kind: "artifact", entityID: art.id, conversationID: owner,
            title: name, snippet: ownerConv?.title, tags: [],
            date: ownerConv?.lastActiveAt ?? .distantPast, rawText: joined, in: db
        )
    }

    /// Expand CJK runs into overlapping 2-char bigrams + individual chars so
    /// FTS5 `unicode61` matches Chinese substrings cleanly without a custom C tokenizer.
    public static func tokenizeForFTS(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var tokens: [String] = []
        var cjkRun: [Character] = []
        var latinRun: [Character] = []

        func flushCJK() {
            guard !cjkRun.isEmpty else { return }
            if cjkRun.count == 1 {
                tokens.append(String(cjkRun[0]))
            } else {
                for i in 0..<(cjkRun.count - 1) {
                    tokens.append(String([cjkRun[i], cjkRun[i + 1]]))
                }
            }
            cjkRun.removeAll(keepingCapacity: true)
        }
        func flushLatin() {
            guard !latinRun.isEmpty else { return }
            tokens.append(String(latinRun))
            latinRun.removeAll(keepingCapacity: true)
        }

        for ch in folded {
            let isCJK = ch.unicodeScalars.first.map { v in
                (0x4E00...0x9FFF).contains(v.value) || (0x3400...0x4DBF).contains(v.value)
            } ?? false
            if isCJK {
                flushLatin()
                cjkRun.append(ch)
            } else if ch.isLetter || ch.isNumber {
                flushCJK()
                latinRun.append(ch)
            } else {
                flushCJK()
                flushLatin()
            }
        }
        flushCJK()
        flushLatin()
        return tokens.joined(separator: " ")
    }

    static func buildFTSQuery(_ raw: String) -> String {
        let tokenized = tokenizeForFTS(raw)
        let parts = tokenized.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty else { return "" }
        // Quote each token so FTS5 operators (-, *, :) can never throw a syntax error.
        return parts.map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"*" }.joined(separator: " AND ")
    }
}
