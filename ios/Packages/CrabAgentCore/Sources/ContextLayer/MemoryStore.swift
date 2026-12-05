import Foundation

/// Write-side rules (design §4.2):
///   1. Explicit statements are written immediately as `asserted`.
///   2. Inferences are `inferred` and must be hedged in replies.
///   3. A new value under the same `(layer, key)` supersedes the old one:
///      the old entry stays in history but is archived out of recall.
///   4. Conflicting asserted facts go to `pending` for the user to settle.
///   5. Nothing here performs I/O; the store persists the returned plan.
public enum MemoryWriter {
    public enum Outcome: Equatable, Sendable {
        case inserted(Memory)
        case superseded(old: Memory, new: Memory)
        case conflictPending(Memory)
        case rejected(String)
    }

    /// Sensitive categories that are not written unless the user asks.
    public static let sensitivePatterns: [String] = [
        "password", "密码", "银行卡", "身份证", "病历", "诊断", "抑郁", "离婚", "出轨",
    ]

    public static func write(
        _ draft: Memory, into existing: [Memory], userRequestedSensitive: Bool, now: Date
    ) -> Outcome {
        if !userRequestedSensitive, sensitivePatterns.contains(where: { draft.content.localizedCaseInsensitiveContains($0) }) {
            return .rejected("sensitive content not written unless requested")
        }
        if draft.confidence == .pending {
            return .conflictPending(draft)
        }
        if let old = existing.first(where: { $0.layer == draft.layer && $0.key == draft.key && !$0.archived }) {
            if old.content == draft.content {
                return .inserted(old)
            }
            if old.confidence == .asserted, draft.confidence == .inferred {
                // An inference never overrides what the user said.
                return .rejected("inference cannot override an asserted fact")
            }
            if old.confidence == .asserted, draft.confidence == .asserted, old.source == .conversation, draft.source == .conversation {
                // Two asserted facts from conversation that disagree: let the user decide.
                var pending = draft
                pending.confidence = .pending
                pending.supersedes = old.id
                return .conflictPending(pending)
            }
            var archivedOld = old
            archivedOld.archived = true
            var next = draft
            next.revision = old.revision + 1
            next.supersedes = old.id
            return .superseded(old: archivedOld, new: next)
        }
        return .inserted(draft)
    }

    /// User confirms a `pending` entry (or an `inferred` one): it becomes
    /// asserted with `lastConfirmedAt = now`.
    public static func confirm(_ memory: Memory, now: Date) -> Memory {
        var m = memory
        m.confidence = .asserted
        m.lastConfirmedAt = now
        m.revision += 1
        return m
    }

    /// Two consecutive user corrections push a preference back to pending
    /// so it stops being applied until re-confirmed (design §4.3).
    public static func corrected(_ memory: Memory, corrections: inout [UUID: Int]) -> Memory {
        corrections[memory.id, default: 0] += 1
        var m = memory
        if corrections[memory.id] ?? 0 >= 2, m.layer == .preference {
            m.confidence = .pending
            m.revision += 1
        }
        return m
    }
}

/// In-memory in tests; the app uses an atomic, protected file. The actor
/// serializes read/modify/write so a failed save cannot advance extraction.
public actor MemoryStore {
    private struct Snapshot: Codable {
        var memories: [Memory] = []
        var corrections: [UUID: Int] = [:]
    }

    private var snapshot: Snapshot
    private let url: URL?
    private let readFailed: Bool

    public init(url: URL? = nil) {
        self.url = url
        if let url {
            do {
                snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
                readFailed = false
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                snapshot = Snapshot()
                readFailed = false
            } catch {
                snapshot = Snapshot()
                readFailed = true
            }
        } else {
            snapshot = Snapshot()
            readFailed = false
        }
    }

    public var memories: [Memory] { snapshot.memories }
    public func all() -> [Memory] { snapshot.memories }

    @discardableResult
    public func load(_ seeds: [Memory]) -> Bool { mutate { $0.memories = seeds } }

    /// Evaluate against the latest snapshot, not a snapshot taken before an await.
    public func write(_ memory: Memory, userRequestedSensitive: Bool, now: Date) -> MemoryWriter.Outcome? {
        if readFailed { return nil }
        if snapshot.memories.contains(where: {
            $0.sourceRef == memory.sourceRef && $0.layer == memory.layer && $0.key == memory.key && $0.content == memory.content
        }) { return .rejected("duplicate candidate") }
        let outcome = MemoryWriter.write(memory, into: snapshot.memories, userRequestedSensitive: userRequestedSensitive, now: now)
        return apply(outcome) ? outcome : nil
    }

    @discardableResult
    public func apply(_ outcome: MemoryWriter.Outcome) -> Bool {
        mutate { state in
            switch outcome {
            case .inserted(let m):
                state.memories.removeAll { $0.id == m.id }
                state.memories.append(m)
            case .superseded(let old, let new):
                if let i = state.memories.firstIndex(where: { $0.id == old.id }) { state.memories[i] = old }
                else { state.memories.append(old) }
                state.memories.append(new)
            case .conflictPending(let m):
                state.memories.append(m)
            case .rejected:
                break
            }
        }
    }

    @discardableResult
    public func confirm(id: UUID, now: Date) -> Bool {
        mutate { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return }
            let selected = state.memories[i]
            if let prior = selected.supersedes,
               let old = state.memories.firstIndex(where: { $0.id == prior }) {
                state.memories[old].archived = true
            }
            state.memories[i] = MemoryWriter.confirm(selected, now: now)
        }
    }

    @discardableResult
    public func noteCorrection(id: UUID) -> Bool {
        mutate { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return }
            let entry = state.memories[i]
            state.memories[i] = MemoryWriter.corrected(entry, corrections: &state.corrections)
        }
    }

    /// Edit the text of an entry in place (user-authored or confirmed).
    /// Keeps id/layer/source; bumps revision so recall snapshots refresh.
    /// Re-checks the sensitive list: an edited-in sensitive fact stops being
    /// sendable until the user re-enables it.
    @discardableResult
    public func edit(id: UUID, content: String, now: Date = .now) -> Bool {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 120 else { return false }
        return update { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return false }
            let sensitive = MemoryWriter.sensitivePatterns.contains { p in
                !p.isEmpty && text.range(of: p, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            state.memories[i].content = text
            state.memories[i].key = ProfileEditor.key(for: text)
            state.memories[i].revision += 1
            state.memories[i].lastConfirmedAt = now
            if sensitive { state.memories[i].allowsModelSend = false }
            return true
        }
    }

    @discardableResult
    public func delete(id: UUID) -> Bool {
        mutate { state in
            state.memories.removeAll { $0.id == id }
            state.corrections[id] = nil
        }
    }

    @discardableResult
    public func setAllowsModelSend(id: UUID, _ allowed: Bool) -> Bool {
        mutate { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return }
            state.memories[i].allowsModelSend = allowed
            if !allowed { state.memories[i].syncScope = .deviceOnly }
            state.memories[i].revision += 1
        }
    }

    /// Toggle whether a memory participates in Tailscale desktop sync.
    /// Sensitive, private, or unsent memories are locked to `.deviceOnly`.
    @discardableResult
    public func setSyncScope(id: UUID, _ scope: MemorySyncScope) -> Bool {
        update { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return false }
            let m = state.memories[i]
            if scope == .sharedWithDesktop {
                guard m.allowsModelSend, m.sensitivity != .private, m.confidence == .asserted,
                      !MemoryWriter.sensitivePatterns.contains(where: { m.content.localizedCaseInsensitiveContains($0) }) else {
                    return false
                }
            }
            state.memories[i].syncScope = scope
            state.memories[i].revision += 1
            return true
        }
    }

    @discardableResult
    public func markSynced(id: UUID, remoteID: Int?, at date: Date = Date()) -> Bool {
        update { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }) else { return false }
            state.memories[i].remoteMemoryID = remoteID ?? state.memories[i].remoteMemoryID
            state.memories[i].lastSyncedAt = date
            return true
        }
    }

    @discardableResult
    public func setPinned(id: UUID, _ pinned: Bool) -> Bool {
        mutate { state in
            guard let i = state.memories.firstIndex(where: { $0.id == id }), state.memories[i].layer == .profile else { return }
            state.memories[i].pinned = pinned
            state.memories[i].revision += 1
        }
    }

    @discardableResult
    public func sweep(now: Date) -> Int {
        let affected = snapshot.memories.indices.filter { snapshot.memories[$0].isArchivedWindow(now: now) && !snapshot.memories[$0].archived }
        let saved = mutate { state in
            for i in affected { state.memories[i].archived = true }
        }
        return saved ? affected.count : 0
    }

    /// Like `update`, but the closure reports whether it touched anything;
    /// a miss returns false without writing.
    private func update(_ change: (inout Snapshot) -> Bool) -> Bool {
        guard !readFailed else { return false }
        var next = snapshot
        guard change(&next) else { return false }
        return persist(next)
    }

    private func mutate(_ change: (inout Snapshot) -> Void) -> Bool {
        guard !readFailed else { return false }
        var next = snapshot
        change(&next)
        return persist(next)
    }

    private func persist(_ next: Snapshot) -> Bool {
        if let url {
            do {
                #if os(iOS)
                let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                #else
                let options: Data.WritingOptions = [.atomic]
                #endif
                try JSONEncoder().encode(next).write(to: url, options: options)
            } catch { return false }
        }
        snapshot = next
        return true
    }
}
