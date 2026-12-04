import Foundation

// MARK: - Todo mutations
//
// Invariants (tools roadmap §3.1):
//   1. Deleting a conversation keeps its todos but unlinks them, so a
//      follow-up the user still owes does not vanish with the chat.
//   2. Archiving a conversation unlinks open follow-ups the same way.
//   3. `complete` is idempotent; re-opening clears `completedAt`.
//   4. The follow-up migration is idempotent: a conversation that already
//      has a follow-up todo is left alone.

public enum TodoMutations {
    public static let titleMaxLength = 120

    public static func create(_ todo: Todo) -> WorkMutation<Todo> {
        WorkMutation(type: "todo.created") { state in
            var created = todo
            created.title = String(todo.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(titleMaxLength))
            guard !created.title.isEmpty else { throw WorkStoreError.invalidTransition("empty todo title") }
            state.todos[created.id] = created
            return created
        }
    }

    /// Field-level patch; `nil` leaves a field untouched. Pass
    /// `clearDue: true` to remove the date.
    public static func update(
        id: String, title: String? = nil, notes: String? = nil,
        dueAt: Date? = nil, clearDue: Bool = false, priority: Todo.Priority? = nil
    ) -> WorkMutation<Todo> {
        WorkMutation(type: "todo.updated") { state in
            guard var todo = state.todos[id] else { throw WorkStoreError.invalidTransition("todo not found") }
            if let title { todo.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(titleMaxLength)) }
            if let notes { todo.notes = notes }
            if clearDue { todo.dueAt = nil } else if let dueAt { todo.dueAt = dueAt }
            if let priority { todo.priority = priority }
            guard !todo.title.isEmpty else { throw WorkStoreError.invalidTransition("empty todo title") }
            state.todos[id] = todo
            return todo
        }
    }

    public static func complete(id: String, done: Bool, now: Date) -> WorkMutation<Todo> {
        WorkMutation(type: "todo.completion_changed") { state in
            guard var todo = state.todos[id] else { throw WorkStoreError.invalidTransition("todo not found") }
            todo.done = done
            todo.completedAt = done ? (todo.completedAt ?? now) : nil
            state.todos[id] = todo
            return todo
        }
    }

    public static func delete(id: String) -> WorkMutation<Void> {
        WorkMutation(type: "todo.deleted") { state in
            state.todos[id] = nil
        }
    }

    public static func link(id: String, toConversation conversationID: String?) -> WorkMutation<Todo> {
        WorkMutation(type: "todo.linked") { state in
            guard var todo = state.todos[id] else { throw WorkStoreError.invalidTransition("todo not found") }
            todo.conversationID = conversationID
            state.todos[id] = todo
            return todo
        }
    }

    /// One-off migration: every conversation with `followUp == true` gets
    /// a todo linked to it, and the flag is cleared. Runs at startup; safe
    /// to call repeatedly.
    public static func migrateFollowUps(now: Date) -> WorkMutation<Int> {
        WorkMutation(type: "todo.follow_ups_migrated") { state in
            var count = 0
            for (id, var conversation) in state.conversations where conversation.followUp == true {
                let already = state.todos.values.contains { $0.conversationID == id && $0.source == .followUp && !$0.done }
                if !already {
                    let todo = Todo(title: conversation.title, conversationID: id, source: .followUp, createdAt: now)
                    state.todos[todo.id] = todo
                    count += 1
                }
                conversation.followUp = nil
                state.conversations[id] = conversation
            }
            return count
        }
    }
}

// MARK: - Read helpers

extension WorkState {
    /// Open todos, follow-ups first (they belong to a conversation the
    /// user can continue), then by due date, then newest.
    public func openTodos() -> [Todo] {
        todos.values.filter { !$0.done }.sorted { a, b in
            if a.isFollowUp != b.isFollowUp { return a.isFollowUp }
            switch (a.dueAt, b.dueAt) {
            case let (l?, r?): if l != r { return l < r }
            case (nil, _?): return false
            case (_?, nil): return true
            case (nil, nil): break
            }
            return a.createdAt > b.createdAt
        }
    }

    /// Open todos for one conversation.
    public func openTodos(conversationID: String) -> [Todo] {
        openTodos().filter { $0.conversationID == conversationID }
    }

    public func hasOpenFollowUp(conversationID: String) -> Bool {
        todos.values.contains { $0.conversationID == conversationID && !$0.done }
    }
}
