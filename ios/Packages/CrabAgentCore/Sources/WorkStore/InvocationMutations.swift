import Foundation

// MARK: - Tool invocation lifecycle
//
// Invariants (design §4, §6):
//   1. Nothing executes before `prepareInvocations` commits a complete turn.
//   2. `claim` is the only path to `.running`; it checks generation, approval
//      and resource binding in the same transaction and consumes the approval.
//   3. A committed receipt is replayed, never re-executed.
//   4. Late receipts after cancel are recorded but cannot advance the task.

public enum InvocationMutations {
    /// Persist the assistant's complete tool-call message and the pending
    /// invocations. Called only after the stream reached a protocol-defined
    /// completion boundary and every call passed schema validation.
    public static func prepare(
        runID: String, turnID: String, calls: [PreparedCall], approvalID: String? = nil
    ) -> WorkMutation<[ToolInvocation]> {
        WorkMutation(type: "invocations.prepared") { state in
            guard var run = state.runs[runID], run.status == .running else {
                throw WorkStoreError.runNotFound(runID)
            }
            var prepared: [ToolInvocation] = []
            for call in calls {
                let execID = "\(run.lineageID)/\(turnID)/\(call.callID)"
                if let existing = state.invocations[execID] {
                    prepared.append(existing)
                    continue
                }
                let digest = try Digest.digestArguments(jsonString: call.argumentsJSON)
                let invocation = ToolInvocation(
                    executionID: execID, runID: runID, turnID: turnID, callID: call.callID,
                    name: call.name, argumentsJSON: call.argumentsJSON, argumentsDigest: digest,
                    approvalID: call.approvalID ?? approvalID
                )
                state.invocations[execID] = invocation
                prepared.append(invocation)
            }
            run.checkpoint = .afterModel
            state.runs[runID] = run
            return prepared
        }
    }

    /// Atomically validate and move an invocation to `.running`.
    /// Returns the existing receipt when the invocation already succeeded, so
    /// the coordinator can replay it without touching the tool.
    public static func claim(
        executionID: String, expectedDigest: String, resourceBinding: String?, now: Date
    ) -> WorkMutation<ClaimResult> {
        WorkMutation(type: "invocation.claimed") { state in
            guard var inv = state.invocations[executionID] else {
                throw WorkStoreError.invocationNotFound(executionID)
            }
            if inv.status == .succeeded, let receipt = inv.receiptJSON {
                return .replay(receipt)
            }
            guard inv.status == .prepared || inv.status == .failed else {
                throw WorkStoreError.notClaimable(inv.status)
            }
            guard inv.argumentsDigest == expectedDigest else { throw WorkStoreError.digestMismatch }
            guard var run = state.runs[inv.runID], run.status == .running else {
                throw WorkStoreError.runNotFound(inv.runID)
            }
            if let approvalID = inv.approvalID {
                guard state.consumedApprovals.contains(approvalID) == false else {
                    throw WorkStoreError.requestAlreadyDecided(approvalID)
                }
                guard let request = state.requests[approvalID] else { throw WorkStoreError.requestNotFound(approvalID) }
                guard request.decision == true else { throw WorkStoreError.requestRejected }
                guard request.actionDigest == inv.argumentsDigest else { throw WorkStoreError.digestMismatch }
                guard request.expiresAt > now else { throw WorkStoreError.requestExpired(approvalID) }
                if let binding = request.binding, binding != resourceBinding {
                    throw WorkStoreError.digestMismatch
                }
                state.consumedApprovals.insert(approvalID)
            }
            inv.status = .running
            state.invocations[executionID] = inv
            run.checkpoint = .beforeTool
            state.runs[run.id] = run
            return .claimed(inv)
        }
    }

    /// Commit a tool result. Idempotent: committing the same receipt twice
    /// yields the same artifact rows. A late receipt for a cancelled task is
    /// stored for audit but does not change the task status.
    public static func commit(
        executionID: String, receipt: ToolReceipt, artifacts: [Artifact], checks: [Check], now: Date
    ) -> WorkMutation<CommitResult> {
        WorkMutation(type: "invocation.committed") { state in
            guard var inv = state.invocations[executionID] else {
                throw WorkStoreError.invocationNotFound(executionID)
            }
            let data = try JSONEncoder.tool.encode(receipt)
            let receiptJSON = String(decoding: data, as: UTF8.self)
            let late = state.runs[inv.runID]?.status != .running
            inv.status = receipt.ok ? .succeeded : .failed
            inv.receiptJSON = receiptJSON
            state.invocations[executionID] = inv
            for artifact in artifacts {
                if let existing = state.artifacts[artifact.id], existing.contentDigest == artifact.contentDigest {
                    continue
                }
                state.artifacts[artifact.id] = artifact
                state.artifactVersions[artifact.id] = artifact.version
            }
            for check in checks { state.checks[check.id] = check }
            if var run = state.runs[inv.runID], run.status == .running {
                run.checkpoint = .afterTool
                state.runs[inv.runID] = run
            }
            if !late, let taskID = state.runs[inv.runID]?.taskID, var task = state.tasks[taskID] {
                if !artifacts.isEmpty { task.hasUsableResult = true }
                task.updatedAt = now
                state.tasks[taskID] = task
            }
            return CommitResult(late: late, receiptJSON: receiptJSON)
        }
    }

    /// Mark as unknown when a crash happened between side effect and commit.
    /// Never auto-retried; surfaced for reconciliation.
    public static func markUnknown(executionID: String, reason: String) -> WorkMutation<Void> {
        WorkMutation(type: "invocation.unknown") { state in
            guard var inv = state.invocations[executionID] else { throw WorkStoreError.invocationNotFound(executionID) }
            inv.status = .unknown
            state.invocations[executionID] = inv
            _ = reason
        }
    }
}

public struct PreparedCall: Sendable {
    public let callID: String
    public let name: String
    public let argumentsJSON: String
    /// Approval request this call is bound to (nil for L1 tools or a
    /// declined L2 call).
    public let approvalID: String?

    public init(callID: String, name: String, argumentsJSON: String, approvalID: String? = nil) {
        self.callID = callID
        self.name = name
        self.argumentsJSON = argumentsJSON
        self.approvalID = approvalID
    }
}

public enum ClaimResult: Sendable {
    case claimed(ToolInvocation)
    case replay(String)
}

public struct CommitResult: Sendable, Equatable {
    public let late: Bool
    public let receiptJSON: String
}

/// Tool receipt. `output`/`error` are serialized into the protocol's tool
/// message for the model; `artifacts` never leave the device and are
/// committed to the store alongside the receipt so the completion judge
/// can see them. `artifacts` is excluded from the Codable form so a
/// replayed receipt (stored as JSON) never re-registers an artifact.
public struct ToolReceipt: Codable, Sendable, Equatable {
    public let ok: Bool
    public let output: String
    public let error: String?
    public let artifacts: [Artifact]

    public init(ok: Bool, output: String, error: String? = nil, artifacts: [Artifact] = []) {
        self.ok = ok
        self.output = output
        self.error = error
        self.artifacts = artifacts
    }

    private enum CodingKeys: String, CodingKey { case ok, output, error }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? ""
        error = try c.decodeIfPresent(String.self, forKey: .error)
        artifacts = []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok)
        try c.encode(output, forKey: .output)
        try c.encodeIfPresent(error, forKey: .error)
    }
}

extension JSONEncoder {
    public static let tool: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}

extension Run {
    /// Lineage root: the first run in a resume chain. Execution IDs are
    /// anchored to it so a resumed run deduplicates against the same tool
    /// call instead of minting a new ID.
    public var lineageID: String {
        previousRunID ?? id
    }
}

extension TaskRequest {
    /// Optional binding to a concrete resource (document id + version,
    /// destination). Stored inside the action digest envelope; exposed as a
    /// property for the claim check.
    public var binding: String? {
        guard let data = actionDigest.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let binding = parsed["binding"] as? String else { return nil }
        return binding
    }
}
