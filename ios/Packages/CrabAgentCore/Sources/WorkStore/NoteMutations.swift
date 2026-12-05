import Foundation

/// Atomic mutations for first-class `Note` entities (upgrade design Phase 3.1).
public enum NoteMutations {
    public static func create(_ note: Note) -> WorkMutation<Note> {
        WorkMutation(type: "note.created") { state in
            var clean = note
            clean.title = clean.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.title.isEmpty { clean.title = "未命名笔记" }
            clean.body = clean.body.trimmingCharacters(in: .whitespacesAndNewlines)
            state.notes[clean.id] = clean
            return clean
        }
    }

    public static func update(
        id: String, title: String? = nil, body: String? = nil, tags: [String]? = nil, now: Date = Date()
    ) -> WorkMutation<Note?> {
        WorkMutation(type: "note.updated") { state in
            guard var existing = state.notes[id] else { return nil }
            if let title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { existing.title = trimmed }
            }
            if let body { existing.body = body.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let tags { existing.tags = Array(tags.prefix(8)) }
            existing.updatedAt = now
            state.notes[id] = existing
            return existing
        }
    }

    public static func delete(id: String) -> WorkMutation<Bool> {
        WorkMutation(type: "note.deleted") { state in
            state.notes.removeValue(forKey: id) != nil
        }
    }
}

extension WorkState {
    /// Notes sorted newest-updated first.
    public func notesSorted() -> [Note] {
        notes.values.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
    }
}
