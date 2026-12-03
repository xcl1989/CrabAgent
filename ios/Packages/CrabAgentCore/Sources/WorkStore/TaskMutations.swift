import Foundation

// MARK: - Task lifecycle mutations
//
// Every function returns a `WorkMutation`; the caller commits it through a
// `WorkStoreProtocol`. State rules mirror `core/task/service.py` and
// `core/task/recovery.py` on desktop: a run finishing is never a task
// finishing, interrupted runs never auto-resume, and a consumed approval
// can never authorize a second action.

public enum TaskMutations {
    /// Create a task and its first run in one transaction. The UI may show
    /// "accepted" only after this commit succeeds.
    public static func start(
        taskID: String, title: String, runID: String, now: Date,
        provider: ProviderSnapshot?, conversationID: String? = nil
    ) -> WorkMutation<Task> {
        WorkMutation(type: "task.started") { state in
            guard state.tasks[taskID] == nil else { throw WorkStoreError.invalidTransition("task exists") }
            let run = Run(id: runID, taskID: taskID, status: .running, generation: 1, providerSnapshot: provider)
            let task = Task(
                id: taskID, title: title, status: .inProgress, activeRunID: runID,
                updatedAt: now, conversationID: conversationID
            )
            state.runs[runID] = run
            state.tasks[taskID] = task
            return task
        }
    }

    /// Explicitly continue an interrupted task with a fresh run. The new
    /// run links to the previous one and inherits the generation + 1, so
    /// late events from the dead run are rejected.
    public static func resume(
        taskID: String, newRunID: String, now: Date, provider: ProviderSnapshot?
    ) -> WorkMutation<Run> {
        WorkMutation(type: "task.resumed") { state in
            guard var task = state.tasks[taskID] else { throw WorkStoreError.taskNotFound(taskID) }
            guard task.status.isActive || task.status == .failed || task.status == .partial else {
                throw WorkStoreError.invalidTransition("cannot resume from \(task.status.rawValue)")
            }
            if let active = task.activeRunID, let run = state.runs[active], run.status == .running {
                throw WorkStoreError.activeRunExists(active)
            }
            // `interrupt`/`finishRun` clear activeRunID; recover the latest
            // run of this task so the resume chain (and execution-ID lineage)
            // is never broken.
            let latest = state.runs.values
                .filter { $0.taskID == taskID }
                .max { ($0.generation, $0.id) < ($1.generation, $1.id) }
            let previous = task.activeRunID ?? latest?.id
            let generation = (previous.flatMap { state.runs[$0]?.generation }) ?? 0
            let run = Run(
                id: newRunID, taskID: taskID, status: .running, generation: generation + 1,
                providerSnapshot: provider, previousRunID: previous
            )
            state.runs[newRunID] = run
            task.activeRunID = newRunID
            task.status = .inProgress
            task.updatedAt = now
            state.tasks[taskID] = task
            return run
        }
    }

    /// Park the task on a user decision. No model request is held while
    /// waiting (design §5).
    public static func requestUser(
        _ request: TaskRequest, now: Date
    ) -> WorkMutation<Void> {
        WorkMutation(type: "request.created") { state in
            guard var task = state.tasks[request.taskID] else { throw WorkStoreError.taskNotFound(request.taskID) }
            guard state.requests[request.id] == nil else { throw WorkStoreError.invalidTransition("request exists") }
            state.requests[request.id] = request
            task.status = .waitingUser
            task.updatedAt = now
            state.tasks[request.taskID] = task
        }
    }

    /// Record a user decision. Idempotent for the same answer; a second,
    /// different answer is rejected. Deciding does NOT execute anything.
    public static func decide(
        requestID: String, approve: Bool, now: Date
    ) -> WorkMutation<TaskRequest> {
        WorkMutation(type: "request.decided") { state in
            guard var request = state.requests[requestID] else { throw WorkStoreError.requestNotFound(requestID) }
            if let existing = request.decision {
                if existing == approve { return request }
                throw WorkStoreError.requestAlreadyDecided(requestID)
            }
            guard request.isPending(now: now) else { throw WorkStoreError.requestExpired(requestID) }
            request.decision = approve
            request.decidedAt = now
            state.requests[requestID] = request
            if !approve {
                if var task = state.tasks[request.taskID], task.status == .waitingUser {
                    task.status = task.hasUsableResult ? .partial : .failed
                    task.updatedAt = now
                    state.tasks[request.taskID] = task
                }
            }
            return request
        }
    }

    /// Mark a run as ended by the system (app backgrounded, crash detected
    /// on launch). Projects the task onto partial/failed/waiting depending
    /// on what has been committed so far; never onto done.
    public static func interrupt(runID: String, reason: String, now: Date) -> WorkMutation<Run?> {
        WorkMutation(type: "run.interrupted") { state in
            guard var run = state.runs[runID], run.status == .running else { return nil }
            run.status = .interrupted
            run.errorCategory = reason
            state.runs[runID] = run
            if let taskID = run.taskID, var task = state.tasks[taskID], task.activeRunID == runID {
                task.activeRunID = nil
                let pending = state.requests.values.contains { $0.taskID == taskID && $0.isPending(now: now) }
                task.status = pending ? .waitingUser : (task.hasUsableResult ? .partial : .failed)
                task.updatedAt = now
                state.tasks[taskID] = task
            }
            return run
        }
    }

    /// User-initiated stop. Bumps the generation so no further tool can be
    /// claimed under this task; late receipts are recorded but never flip
    /// the task back.
    public static func cancel(taskID: String, now: Date) -> WorkMutation<Task> {
        WorkMutation(type: "task.cancelled") { state in
            guard var task = state.tasks[taskID] else { throw WorkStoreError.taskNotFound(taskID) }
            guard !task.status.isClosed else { return task }
            if let runID = task.activeRunID, var run = state.runs[runID], run.status == .running {
                run.status = .cancelled
                run.generation += 1
                state.runs[runID] = run
            }
            task.status = .cancelled
            task.activeRunID = nil
            task.updatedAt = now
            state.tasks[taskID] = task
            return task
        }
    }

    /// Declare that a task has a usable result that is not a file
    /// artifact — for a conversational task the reply itself is the
    /// deliverable. Must be committed *before* `finishRun` so the
    /// completion judge sees it. Required checks, if any were registered,
    /// still gate `done`.
    public static func markUsableResult(taskID: String, now: Date) -> WorkMutation<Task> {
        WorkMutation(type: "task.usable_result") { state in
            guard var task = state.tasks[taskID] else { throw WorkStoreError.taskNotFound(taskID) }
            task.hasUsableResult = true
            task.updatedAt = now
            state.tasks[taskID] = task
            return task
        }
    }

    /// Finalize a run and let the completion judge decide the task status.
    public static func finishRun(
        runID: String, status: RunStatus, resultSummary: String, now: Date
    ) -> WorkMutation<Task?> {
        WorkMutation(type: "run.finished") { state in
            guard var run = state.runs[runID] else { throw WorkStoreError.runNotFound(runID) }
            run.status = status
            state.runs[runID] = run
            guard let taskID = run.taskID, var task = state.tasks[taskID] else { return nil }
            if task.activeRunID == runID { task.activeRunID = nil }
            if !resultSummary.isEmpty { task.resultSummary = resultSummary }
            task.updatedAt = now
            switch status {
            case .completed:
                task.status = Completion.judge(task: task, state: state, now: now)
            case .interrupted:
                let pending = state.requests.values.contains { $0.taskID == taskID && $0.isPending(now: now) }
                task.status = pending ? .waitingUser : (task.hasUsableResult ? .partial : .failed)
            case .failed:
                task.status = task.hasUsableResult ? .partial : .failed
            case .cancelled:
                if !task.status.isClosed { task.status = .cancelled }
            case .running:
                break
            }
            state.tasks[taskID] = task
            return task
        }
    }
}

// MARK: - Completion judge

/// Deterministic completion verdict (design §5). "Run ended" is never
/// "task done": artifacts must exist, be readable and pass every required
/// check for the current artifact version.
public enum Completion {
    public static func judge(task: Task, state: WorkState, now: Date) -> TaskStatus {
        let pending = state.requests.values.contains { $0.taskID == task.id && $0.isPending(now: now) }
        if pending { return .waitingUser }

        let artifacts = state.artifacts.values.filter { $0.taskID == task.id }
        let usable = !artifacts.isEmpty || task.hasUsableResult
        guard usable else { return .failed }

        let latestVersion = artifacts.map(\.version).max() ?? 0
        let checks = state.checks.values.filter { $0.taskID == task.id && $0.required }
        let stale = checks.contains { $0.artifactVersion != latestVersion }
        if stale || checks.contains(where: { $0.state == .failed }) || checks.contains(where: { $0.state == .pending }) {
            return .partial
        }
        if !artifacts.isEmpty, artifacts.contains(where: { state.artifactVersions[$0.id] == nil }) {
            return .partial
        }
        return .done
    }
}
