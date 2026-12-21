import Foundation

// MARK: - Conversation mutations
//
// Invariants (roadmap §2.2):
//   1. Message `seq` values are assigned by the store, never by the caller,
//      and are strictly increasing per conversation.
//   2. Appending to an archived conversation un-archives it (the user chose
//      to continue it); the UI may still hide it until the list refreshes.
//   3. A conversation that owns a task with an active run cannot be deleted.
//   4. Deleting a conversation removes its transcript and document
//      bindings in the same transaction; artifact *files* are the caller's
//      responsibility because the store never touches the file system.

public enum ConversationMutations {
    public static let titleMaxLength = 40

    /// Create a conversation. Returns the stored row.
    public static func create(title: String, now: Date) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.created") { state in
            let trimmed = Self.normalizeTitle(title) ?? "新对话"
            let conversation = Conversation(title: trimmed, lastActiveAt: now, createdAt: now)
            state.conversations[conversation.id] = conversation
            return conversation
        }
    }

    /// Create a conversation with a caller-chosen id (migration / tests).
    /// Throws if the id is already taken.
    public static func create(id: String, title: String, now: Date) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.created") { state in
            guard state.conversations[id] == nil else {
                throw WorkStoreError.invalidTransition("conversation exists")
            }
            let trimmed = Self.normalizeTitle(title) ?? "新对话"
            let conversation = Conversation(id: id, title: trimmed, lastActiveAt: now, createdAt: now)
            state.conversations[id] = conversation
            return conversation
        }
    }

    /// Append a batch of messages (one user turn plus whatever the loop
    /// produced). Sequence numbers are assigned here. Returns the stored
    /// messages in order.
    public static func append(
        conversationID: String, messages: [ConversationMessage], now: Date
    ) -> WorkMutation<[ConversationMessage]> {
        WorkMutation(type: "conversation.messages_appended") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            guard !messages.isEmpty else { return [] }
            var seq = state.messageSeq[conversationID] ?? 0
            var stored: [ConversationMessage] = []
            stored.reserveCapacity(messages.count)
            for message in messages {
                seq &+= 1
                stored.append(ConversationMessage(
                    conversationID: conversationID, seq: seq, role: message.role,
                    content: message.content, toolCallIDs: message.toolCallIDs,
                    toolCallID: message.toolCallID, toolName: message.toolName,
                    createdAt: message.createdAt, reasoning: message.reasoning,
                    toolTraces: message.toolTraces, steps: message.steps, attachments: message.attachments
                ))
            }
            state.messageSeq[conversationID] = seq
            state.messages[conversationID, default: []].append(contentsOf: stored)
            conversation.lastMessageSeq = seq
            conversation.lastActiveAt = now
            if conversation.archived { conversation.archived = false }
            state.conversations[conversationID] = conversation
            return stored
        }
    }

    public static func rename(conversationID: String, title: String) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.renamed") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            conversation.title = Self.normalizeTitle(title) ?? conversation.title
            state.conversations[conversationID] = conversation
            return conversation
        }
    }

    public static func setFollowUp(conversationID: String, marked: Bool) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.follow_up_changed") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            guard !conversation.archived else { throw WorkStoreError.invalidTransition("conversation archived") }
            conversation.followUp = marked
            state.conversations[conversationID] = conversation
            return conversation
        }
    }

    public static func setArchived(conversationID: String, archived: Bool) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.archived") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            conversation.archived = archived
            if archived {
                conversation.followUp = false
                // Same rule as delete: the follow-up stays as a plain todo.
                for (id, var todo) in state.todos where todo.conversationID == conversationID && !todo.done {
                    todo.conversationID = nil
                    state.todos[id] = todo
                }
            }
            state.conversations[conversationID] = conversation
            return conversation
        }
    }

    /// Record an imported document and bind it to a conversation.
    /// Idempotent on document id. The document's own `conversationID` is
    /// the binding, so one record can never leak into another
    /// conversation's tool scope.
    public static func attachDocument(_ document: ImportedDocument) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.document_attached") { state in
            guard var conversation = state.conversations[document.conversationID] else {
                throw WorkStoreError.conversationNotFound(document.conversationID)
            }
            state.importedDocuments[document.id] = document
            if !conversation.documentIDs.contains(document.id) {
                conversation.documentIDs.append(document.id)
            }
            state.conversations[document.conversationID] = conversation
            return conversation
        }
    }

    /// Unbind a document from a conversation and drop its record when no
    /// other conversation references it. Returns the relative path to
    /// delete when the record was removed, nil when still referenced.
    public static func detachDocument(conversationID: String, documentID: String) -> WorkMutation<String?> {
        WorkMutation(type: "conversation.document_detached") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            conversation.documentIDs.removeAll { $0 == documentID }
            state.conversations[conversationID] = conversation
            let stillReferenced = state.conversations.values.contains { $0.documentIDs.contains(documentID) }
            if stillReferenced { return nil }
            let path = state.importedDocuments[documentID]?.relativePath
            state.importedDocuments[documentID] = nil
            return path
        }
    }

    /// Delete the conversation, its transcript and any document record
    /// that no other conversation references. Refuses when any task in
    /// this conversation still has a running run. Returns the
    /// container-relative paths the caller may delete from disk.
    public static func delete(conversationID: String, now: Date) -> WorkMutation<[String]> {
        WorkMutation(type: "conversation.deleted") { state in
            guard let conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            let taskIDs = Set(state.tasks.values.filter { $0.conversationID == conversationID }.map(\.id))
            for run in state.runs.values where run.taskID.map(taskIDs.contains) == true && run.status == .running {
                throw WorkStoreError.activeRunExists(run.id)
            }
            let removedMessages = state.messages[conversationID] ?? []
            state.conversations[conversationID] = nil
            state.messages[conversationID] = nil
            state.messageSeq[conversationID] = nil
            // Keep the todos the user still owes; only drop the link.
            for (id, var todo) in state.todos where todo.conversationID == conversationID {
                todo.conversationID = nil
                state.todos[id] = todo
            }
            var orphaned: [String] = []
            for msg in removedMessages {
                for att in msg.attachments { orphaned.append(att.relativePath) }
            }
            for documentID in conversation.documentIDs {
                let stillReferenced = state.conversations.values.contains { $0.documentIDs.contains(documentID) }
                if !stillReferenced, let document = state.importedDocuments[documentID] {
                    orphaned.append(document.relativePath)
                    state.importedDocuments[documentID] = nil
                }
            }
            _ = now
            return orphaned
        }
    }

    /// Advance the memory-extraction cursor. Only moves forward.
    public static func advanceExtractionCursor(conversationID: String, to seq: UInt64) -> WorkMutation<Void> {
        WorkMutation(type: "conversation.extraction_cursor_advanced") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            if seq > conversation.memoryExtractionCursor {
                conversation.memoryExtractionCursor = seq
            }
            state.conversations[conversationID] = conversation
        }
    }

    /// Store the auto-archive result (tools roadmap §2.3) and advance the
    /// archive cursor in the same transaction, so a crash between "summary
    /// written" and "cursor moved" re-summarises instead of skipping.
    /// The title is left alone: it is named from the first user message
    /// and the user may have renamed it since.
    public static func archive(
        conversationID: String, summary: String, tags: [String], through seq: UInt64
    ) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.archived_summary") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            conversation.summary = trimmed.isEmpty ? nil : String(trimmed.prefix(summaryMaxLength))
            conversation.tags = Array(tags.prefix(maxTags))
            if seq > conversation.archiveCursor { conversation.archiveCursor = seq }
            state.conversations[conversationID] = conversation
            return conversation
        }
    }

    public static let summaryMaxLength = 120
    public static let maxTags = 5

    /// Attach the model's conclusion to an imported document (tools roadmap
    /// §2.1). Idempotent: the last writer wins, which lets a retry replace
    /// an empty or failed summary.
    public static func setDocumentSummary(documentID: String, summary: String) -> WorkMutation<ImportedDocument> {
        WorkMutation(type: "conversation.document_summarised") { state in
            guard var document = state.importedDocuments[documentID] else {
                throw WorkStoreError.invalidTransition("document not found")
            }
            document.autoSummary = summary
            state.importedDocuments[documentID] = document
            return document
        }
    }

    /// Persist a rolling conversation summary for context-window compression
    /// (upgrade design Phase 1.4). Only moves `compressedUpToSeq` forward.
    public static func setCompressedSummary(
        conversationID: String, summary: String, upToSeq seq: UInt64
    ) -> WorkMutation<Conversation> {
        WorkMutation(type: "conversation.context_compressed") { state in
            guard var conversation = state.conversations[conversationID] else {
                throw WorkStoreError.conversationNotFound(conversationID)
            }
            if seq >= conversation.compressedUpToSeq {
                conversation.compressedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
                conversation.compressedUpToSeq = seq
            }
            state.conversations[conversationID] = conversation
            return conversation
        }
    }

    /// Accumulate token usage into the daily (date, provider, model) bucket.
    public static func recordUsage(
        dateKey: String, providerType: String, modelID: String,
        inputTokens: Int, outputTokens: Int, reasoningTokens: Int = 0, now: Date = Date()
    ) -> WorkMutation<UsageRecord> {
        WorkMutation(type: "usage.recorded") { state in
            let key = "\(dateKey)|\(providerType)|\(modelID)"
            var record = state.usageRecords[key] ?? UsageRecord(
                dateKey: dateKey, providerType: providerType, modelID: modelID,
                inputTokens: 0, outputTokens: 0, reasoningTokens: 0, requestCount: 0, updatedAt: now
            )
            record.inputTokens += max(0, inputTokens)
            record.outputTokens += max(0, outputTokens)
            record.reasoningTokens += max(0, reasoningTokens)
            record.requestCount += 1
            record.updatedAt = now
            state.usageRecords[key] = record
            return record
        }
    }

    public static func markCaptureOffered(conversationID: String) -> WorkMutation<Void> {
        WorkMutation(type: "conversation.capture_offered") { state in
            guard var conversation = state.conversations[conversationID] else { return }
            conversation.captureOffered = true
            state.conversations[conversationID] = conversation
        }
    }

    /// Record a standalone artifact (e.g. weekly review export) along with an
    /// owning completed Task so ArtifactPanelView and FTS5 search discover it.
    public static func recordArtifact(
        _ artifact: Artifact, taskTitle: String, conversationID: String, now: Date
    ) -> WorkMutation<Artifact> {
        WorkMutation(type: "conversation.artifact_recorded") { state in
            if state.tasks[artifact.taskID] == nil {
                state.tasks[artifact.taskID] = Task(
                    id: artifact.taskID,
                    title: taskTitle,
                    status: .done,
                    resultSummary: artifact.relativePath,
                    hasUsableResult: true,
                    updatedAt: now,
                    conversationID: conversationID
                )
            }
            state.artifacts[artifact.id] = artifact
            return artifact
        }
    }

    /// Remove the trailing assistant message from a conversation (used by
    /// "重新生成" so the prior user prompt can be re-run without duplication).
    public static func removeLastAssistant(conversationID: String) -> WorkMutation<Bool> {
        WorkMutation(type: "conversation.last_assistant_removed") { state in
            guard var msgs = state.messages[conversationID],
                  let last = msgs.last,
                  last.role == .assistant else {
                return false
            }
            msgs.removeLast()
            state.messages[conversationID] = msgs
            if var conv = state.conversations[conversationID] {
                conv.lastMessageSeq = msgs.last?.seq ?? 0
                state.conversations[conversationID] = conv
            }
            return true
        }
    }

    static func normalizeTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(titleMaxLength))
    }
}

// MARK: - Read helpers

extension WorkState {
    /// Active conversations, most recently active first.
    public func conversationsSorted(includeArchived: Bool = false) -> [Conversation] {
        conversations.values
            .filter { includeArchived || !$0.archived }
            .sorted { ($0.lastActiveAt, $0.id) > ($1.lastActiveAt, $1.id) }
    }

    /// Transcript of a conversation in seq order.
    public func transcript(conversationID: String) -> [ConversationMessage] {
        (messages[conversationID] ?? []).sorted { $0.seq < $1.seq }
    }

    /// Messages with `seq` in `(after, ...]`, i.e. not yet mined by the
    /// extraction pass.
    public func transcript(conversationID: String, afterSeq: UInt64) -> [ConversationMessage] {
        transcript(conversationID: conversationID).filter { $0.seq > afterSeq }
    }

    /// Paginated slice of a conversation's transcript in ascending `seq` order.
    /// When `beforeSeq` is nil, returns the newest `limit` messages; otherwise
    /// returns up to `limit` messages strictly before `beforeSeq`.
    public func transcriptPage(
        conversationID: String,
        beforeSeq: UInt64? = nil,
        limit: Int = 100
    ) -> (messages: [ConversationMessage], hasMore: Bool) {
        let clamped = max(1, limit)
        let all = transcript(conversationID: conversationID)
        let pool = beforeSeq.map { cut in all.filter { $0.seq < cut } } ?? all
        guard pool.count > clamped else { return (pool, false) }
        return (Array(pool.suffix(clamped)), true)
    }

    /// Documents bound to a conversation, in import order.
    public func documents(conversationID: String) -> [ImportedDocument] {
        guard let conversation = conversations[conversationID] else { return [] }
        return conversation.documentIDs.compactMap { importedDocuments[$0] }.sorted { $0.importedAt < $1.importedAt }
    }

    /// Conversations that have messages the archive pass has not seen yet.
    public func conversationsPendingArchive() -> [Conversation] {
        conversationsSorted(includeArchived: true).filter { $0.lastMessageSeq > $0.archiveCursor }
    }
}