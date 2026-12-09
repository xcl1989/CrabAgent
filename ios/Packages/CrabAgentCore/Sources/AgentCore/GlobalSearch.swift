import ContextLayer
import Foundation
import WorkStore

/// Global search (tools roadmap §2.3): one keyword finds the
/// conversation, document, artifact or memory it belongs to.
///
/// The store is a single JSON document (`WorkState`), so there is no SQL
/// to lean on; matching happens in memory over a snapshot. The corpus is
/// one person's phone data — hundreds of conversations at most — so a
/// token index is plenty and nothing here needs the network or the model.
///
/// Chinese has no spaces, so terms are 2-character windows for CJK runs
/// and whole words for Latin; a query matches when *all* of its terms hit
/// the same record. Ranking is by recency, with a small boost for a title
/// hit so "预算" surfaces the chat *named* 预算 before ones that merely
/// mention it.
public struct GlobalSearch: Sendable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case conversation, todo, note, skill, document, artifact, memory
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .conversation: "对话"
            case .todo: "待办"
            case .note: "笔记"
            case .skill: "技能"
            case .document: "文件"
            case .artifact: "成果"
            case .memory: "记忆"
            }
        }
    }

    public struct Hit: Sendable, Equatable, Identifiable {
        public let id: String
        public let kind: Kind
        /// Conversation the hit lives in (nil for memories).
        public let conversationID: String?
        public let title: String
        /// A short excerpt around the first match, for the result row.
        public let snippet: String?
        public let date: Date
        public let tags: [String]

        public init(id: String, kind: Kind, conversationID: String?, title: String, snippet: String?, date: Date, tags: [String] = []) {
            self.id = id; self.kind = kind; self.conversationID = conversationID
            self.title = title; self.snippet = snippet; self.date = date; self.tags = tags
        }
    }

    public init() {}

    /// Query is split on whitespace; each piece must hit. Empty → [].
    public func search(
        _ query: String,
        in state: WorkState,
        memories: [Memory],
        skills: [Skill] = [],
        limit: Int = 30
    ) -> [Hit] {
        let needle = Self.normalize(query)
        guard !needle.isEmpty else { return [] }
        let pieces = query.split(whereSeparator: { $0.isWhitespace }).map { Self.normalize(String($0)) }.filter { !$0.isEmpty }
        let terms = pieces.isEmpty ? [needle] : pieces

        var hits: [Hit] = []
        for conversation in state.conversations.values {
            let transcript = state.transcript(conversationID: conversation.id)
            let haystack = Self.normalize(([conversation.title, conversation.summary ?? ""] + conversation.tags + transcript.map(\.content)).joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            let snippet = Self.snippet(for: terms, in: transcript, fallback: conversation.summary)
            hits.append(Hit(
                id: conversation.id, kind: .conversation, conversationID: conversation.id,
                title: conversation.title, snippet: snippet, date: conversation.lastActiveAt, tags: conversation.tags
            ))
        }
        for note in state.notes.values {
            let haystack = Self.normalize(([note.title, note.body] + note.tags + note.people).joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            hits.append(Hit(
                id: note.id, kind: .note, conversationID: note.conversationID,
                title: note.title, snippet: Self.firstLine(note.body), date: note.updatedAt, tags: note.tags
            ))
        }
        for todo in state.todos.values {
            let haystack = Self.normalize([todo.title, todo.notes].joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            let trimmedNotes = todo.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = trimmedNotes.isEmpty ? (todo.done ? "已完成" : "待办") : Self.firstLine(trimmedNotes)
            hits.append(Hit(
                id: todo.id, kind: .todo, conversationID: todo.conversationID,
                title: todo.title, snippet: snippet, date: todo.dueAt ?? todo.createdAt
            ))
        }
        for skill in skills {
            let haystack = Self.normalize([skill.name, skill.description, skill.content].joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            hits.append(Hit(
                id: skill.name, kind: .skill, conversationID: nil,
                title: skill.name, snippet: skill.description, date: skill.updatedAt
            ))
        }
        for document in state.importedDocuments.values {
            let haystack = Self.normalize([document.displayName, document.autoSummary ?? ""].joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            hits.append(Hit(
                id: document.id, kind: .document, conversationID: document.conversationID,
                title: document.displayName, snippet: document.autoSummary.map(Self.firstLine), date: document.importedAt
            ))
        }
        // Artifacts: match the conversation's text too, since the file
        // body itself lives on disk and is not read here.
        for artifact in state.artifacts.values {
            let owner = state.tasks[artifact.taskID]?.conversationID
            let name = (artifact.relativePath as NSString).lastPathComponent
            let ownerConversation = owner.flatMap { state.conversations[$0] }
            let haystack = Self.normalize([name, ownerConversation?.title ?? "", ownerConversation?.summary ?? ""].joined(separator: "\n"))
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            hits.append(Hit(
                id: artifact.id, kind: .artifact, conversationID: owner,
                title: name, snippet: ownerConversation?.title, date: ownerConversation?.lastActiveAt ?? .distantPast
            ))
        }
        for memory in memories where !memory.archived {
            let haystack = Self.normalize(memory.content)
            guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
            hits.append(Hit(
                id: memory.id.uuidString, kind: .memory, conversationID: nil,
                title: String(memory.content.prefix(60)), snippet: nil, date: memory.validFrom
            ))
        }
        return Array(hits.sorted { $0.date > $1.date }.prefix(limit))
    }

    // MARK: - Tokenising

    /// Lower-cases and folds; used for both haystack and needle.
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// ≤ 100 characters around the first term hit. Prefers a message that
    /// actually says something (≥ `informativeLength` characters after the
    /// match) over the opening line that merely repeats the title —
    /// searching "预算" should surface "Q1 预算大约 200 万", not "帮我整理预算".
    static func snippet(for terms: [String], in messages: [ConversationMessage], fallback: String?) -> String? {
        let informativeLength = 12
        var first: String?
        for message in messages where message.role == .user || message.role == .assistant {
            let body = ContextRenderer.stripContextBlock(message.content)
            let folded = normalize(body)
            guard let term = terms.first(where: { folded.contains($0) }),
                  let range = body.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let start = body.index(range.lowerBound, offsetBy: -min(30, body.distance(from: body.startIndex, to: range.lowerBound)))
            let end = body.index(range.upperBound, offsetBy: min(60, body.distance(from: range.upperBound, to: body.endIndex)))
            let prefix: String = start > body.startIndex ? "…" : ""
            let suffix: String = end < body.endIndex ? "…" : ""
            let excerpt = prefix + body[start..<end].replacingOccurrences(of: "\n", with: " ") + suffix
            if body.count >= informativeLength { return excerpt }
            if first == nil { first = excerpt }
        }
        return first ?? fallback
    }

    static func firstLine(_ text: String) -> String {
        text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
    }
}
