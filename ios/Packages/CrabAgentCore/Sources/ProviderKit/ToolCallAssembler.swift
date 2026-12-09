import Foundation

/// Assembles streamed tool-call fragments into complete calls without
/// guessing. Mirrors `core/agent/tool_call_stream.py` on desktop; the same
/// fixtures (`contracts/stream/`) must produce identical results on both.
///
/// Rules:
///   - Fragments are reconciled by `id` and by `index`; a declaration that
///     links fragments seen earlier under separate keys merges them.
///   - Any irreconcilable conflict sets `ambiguous`; ambiguous output is
///     never executed.
///   - Anonymous argument fragments (no id/index/name) attach to the single
///     call only when exactly one call exists.
///   - When the protocol supplies a completion snapshot, it wins over the
///     patched-together deltas if names agree; otherwise the turn is
///     ambiguous.
public struct ToolCallAssembler: Sendable {
    private struct Call: Sendable {
        var id = ""
        var name = ""
        var index: Int?
        var fragments: [(Int, String)] = []
    }

    private var calls: [Call] = []
    private var byIndex: [Int: Int] = [:]   // index → position in calls
    private var byID: [String: Int] = [:]   // id → position in calls
    private var anonymous: [(Int, String)] = []
    private var sequence = 0
    private var conflict = false

    public init() {}

    public mutating func add(_ fragment: ToolCallFragment) {
        sequence += 1
        let idx = fragment.index
        let cid = fragment.id
        let name = fragment.name
        let args = fragment.argumentsDelta

        if cid == nil, idx == nil, name == nil {
            if !args.isEmpty { anonymous.append((sequence, args)) }
            return
        }

        var posByID: Int? = cid.flatMap { byID[$0] }
        var posByIndex: Int? = idx.flatMap { byIndex[$0] }

        if let p = posByID, let q = posByIndex, p != q {
            // Link fragments seen under separate keys: `a` was keyed by `id`
            // (so it must not already hold a different index) and `b` was
            // keyed only by `index` (so it must not already hold a different id).
            let a = calls[p], b = calls[q]
            if !b.id.isEmpty || a.index != nil || (!a.name.isEmpty && !b.name.isEmpty && a.name != b.name) {
                conflict = true
                return
            }
            var merged = a
            if merged.name.isEmpty { merged.name = b.name }
            merged.index = b.index
            merged.fragments.append(contentsOf: b.fragments)
            calls[p] = merged
            calls.remove(at: q)
            // Rebuild indexes after removal.
            rebuildIndex()
            posByID = cid.flatMap { byID[$0] }
            posByIndex = posByID
        }

        var pos: Int
        if let p = posByID ?? posByIndex {
            pos = p
        } else {
            calls.append(Call())
            pos = calls.count - 1
        }

        if let cid, !calls[pos].id.isEmpty, calls[pos].id != cid { conflict = true; return }
        if let idx, let existing = calls[pos].index, existing != idx { conflict = true; return }
        if let name, !calls[pos].name.isEmpty, calls[pos].name != name { conflict = true; return }

        if let cid { calls[pos].id = cid; byID[cid] = pos }
        if let idx { calls[pos].index = idx; byIndex[idx] = pos }
        if let name { calls[pos].name = name }
        if !args.isEmpty { calls[pos].fragments.append((sequence, args)) }
    }

    private mutating func rebuildIndex() {
        byID = [:]
        byIndex = [:]
        for (i, c) in calls.enumerated() {
            if !c.id.isEmpty { byID[c.id] = i }
            if let x = c.index { byIndex[x] = i }
        }
    }

    public struct Result: Sendable, Equatable {
        public let calls: [AssembledCall]
        /// True when fragments could not be reconciled. Never execute.
        public let ambiguous: Bool
    }

    public struct AssembledCall: Sendable, Equatable {
        public let id: String
        public let name: String
        public let argumentsJSON: String
    }

    /// Reconcile against a protocol completion snapshot (Responses API
    /// `response.completed`). Returns the snapshot when names agree, else
    /// marks ambiguous.
    public func reconcile(snapshot: [AssembledCall], deltaResult: Result, finishReason: String?) -> Result {
        guard finishReason == "tool_calls" else { return deltaResult }
        let snapshotNames = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0.name) })
        if deltaResult.calls.contains(where: { snapshotNames[$0.id] != $0.name }) {
            return Result(calls: deltaResult.calls, ambiguous: true)
        }
        return Result(calls: snapshot, ambiguous: false)
    }

    public consuming func finish() -> Result {
        let complete = calls.enumerated().filter { !$0.element.id.isEmpty && !$0.element.name.isEmpty }
        var ambiguous = conflict || complete.count != calls.count
        if !anonymous.isEmpty && complete.count != 1 { ambiguous = true }
        var ordered = complete
        if ordered.allSatisfy({ $0.element.index != nil }) {
            ordered.sort { ( $0.element.index!, $0.offset) < ($1.element.index!, $1.offset) }
        }
        let assembled: [AssembledCall] = ordered.map { _, c in
            let fragments = c.fragments + anonymous
            let args = ambiguous ? "" : fragments.sorted { $0.0 < $1.0 }.map(\.1).joined()
            return AssembledCall(id: c.id, name: c.name, argumentsJSON: args)
        }
        return Result(calls: assembled, ambiguous: ambiguous)
    }
}
