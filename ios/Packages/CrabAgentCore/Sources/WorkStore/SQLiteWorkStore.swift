import Foundation
import GRDB

/// SQLite-backed `WorkStoreProtocol` with the *same* semantics as
/// `InMemoryWorkStore`.
///
/// Design note (P1): the whole `WorkState` is one JSON document in a single
/// row; every `commit` runs read → apply mutation → write inside one
/// `DatabaseQueue` transaction. With one device and at most one active run
/// this is correct and makes both implementations provably identical (the
/// same mutation tests run against both). Splitting into per-entity tables
/// is a later optimisation behind this same protocol.
public final class SQLiteWorkStore: WorkStoreProtocol, @unchecked Sendable {
    private let queue: DatabaseQueue
    private let events: WorkEventLog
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
        // Default journal mode; WAL would need the side files handled on backup.
        if inMemory {
            queue = try DatabaseQueue(configuration: config)
        } else {
            queue = try DatabaseQueue(path: path, configuration: config)
        }
        events = WorkEventLog()
        try migrator.migrate(queue)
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
        return migrator
    }

    public func read<T: Sendable>(_ body: @escaping @Sendable (WorkState) throws -> T) async throws -> T {
        let queue = self.queue
        let decoder = self.decoder
        return try await _Concurrency.Task.detached(priority: .userInitiated) {
            try await queue.read { db in
                let state = try SQLiteWorkStore.load(db, decoder: decoder)
                return try body(state)
            }
        }.value
    }

    public func commit<T: Sendable>(_ mutation: WorkMutation<T>) async throws -> T {
        let queue = self.queue
        let encoder = self.encoder
        let decoder = self.decoder
        let events = self.events
        return try await _Concurrency.Task.detached(priority: .userInitiated) {
            let (result, seq) = try await queue.write { db -> (T, UInt64) in
                var state = try SQLiteWorkStore.load(db, decoder: decoder)
                let result = try mutation.apply(&state)
                state.eventSeq &+= 1
                let payload = try encoder.encode(state)
                try db.execute(sql: """
                    INSERT INTO work_state (id, payload, event_seq, updated_at) VALUES (1, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, event_seq = excluded.event_seq, updated_at = excluded.updated_at
                    """, arguments: [payload, Int64(state.eventSeq), Date()])
                return (result, state.eventSeq)
            }
            await events.append(WorkEvent(seq: seq, type: mutation.type))
            return result
        }.value
    }

    /// Exposed for the UI timeline, mirroring `InMemoryWorkStore.events`.
    public func eventLog() -> WorkEventLog { events }

    private static func load(_ db: Database, decoder: JSONDecoder) throws -> WorkState {
        guard let row = try Row.fetchOne(db, sql: "SELECT payload FROM work_state WHERE id = 1") else {
            return WorkState()
        }
        let data: Data = row["payload"]
        return try decoder.decode(WorkState.self, from: data)
    }
}
