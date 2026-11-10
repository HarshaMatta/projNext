import Foundation

public enum ReconciliationEngine {
    /// Detects conflicting deadlines across active tasks and pending assistant proposals.
    /// A conflict exists when an incoming proposal recommends a deadline that differs from
    /// the current task's confirmed deadline.
    public static func detectDeadlineConflicts(
        tasks: [TaskRecord],
        proposals: [ProposalRecord]
    ) -> [DeadlineConflict] {
        var conflicts: [DeadlineConflict] = []
        let taskMap = Dictionary(uniqueKeysWithValues: tasks.map { ($0.metadata.id, $0) })

        for proposal in proposals where proposal.status == .pending {
            for diff in proposal.diffs where diff.field == .due {
                guard let proposedJson = diff.proposedValue,
                      case let .object(dueObj) = proposedJson,
                      let proposedDue = try? DueValue(json: dueObj) else {
                    continue
                }

                for targetId in proposal.targetEntityIds {
                    guard let task = taskMap[targetId] else { continue }
                    if task.content.due != proposedDue {
                        conflicts.append(
                            DeadlineConflict(
                                taskId: task.metadata.id,
                                taskTitle: task.content.title,
                                currentDeadline: task.content.due,
                                proposedDeadline: proposedDue,
                                sourceTitle: proposal.sourceTitle,
                                proposalId: proposal.id
                            )
                        )
                    }
                }
            }
        }
        return conflicts
    }

    /// Generates a version-checked selective inverse patch to undo a specific field change.
    /// Fails with `RepositoryError.revisionConflict` if the task's confirmed revision has advanced
    /// beyond `expectedRevision`, ensuring subsequent edits to other fields or newer revisions are preserved.
    public static func generateSelectiveUndoPatch(
        task: TaskRecord,
        workspaceId: DomainID,
        field: FieldName,
        previousValue: JSONValue?,
        expectedRevision: Int64,
        mutationId: DomainID
    ) throws -> MutationRequest {
        guard task.metadata.revision == expectedRevision else {
            throw RepositoryError.revisionConflict
        }

        var patch: JSONObject = [:]
        patch[field.rawValue] = previousValue ?? .null

        return try MutationRequest(
            mutationId: mutationId,
            workspaceId: workspaceId,
            entityId: task.metadata.id,
            action: "update_task",
            expectedRevision: expectedRevision,
            data: patch
        )
    }

    /// Enforces the Next V2 invariant that absence from an external assistant summary or query
    /// NEVER triggers deletion or completion of a task.
    /// Returns the list of inferred deletions, which must always be strictly empty.
    public static func enforceNoOmissionInference(
        tasks: [TaskRecord],
        summaryTaskIds: Set<DomainID>
    ) -> [DomainID] {
        // Invariant: Omission never implies deletion or completion.
        // We evaluate omitted tasks and ensure zero deletions are generated.
        let omittedTasks = tasks.filter { !summaryTaskIds.contains($0.metadata.id) }
        _ = omittedTasks // Omitted tasks are preserved untouched.
        return []
    }

    /// Evaluates connection health based on decoupled dual timestamps.
    /// Distinguishes failed runs (attempted > successful) from stale connections (>24h without success).
    public static func evaluateConnectionHealth(
        lastAttemptedAt: Instant?,
        lastSuccessfulAt: Instant?,
        now: Instant? = nil
    ) -> String {
        guard let attempted = lastAttemptedAt else {
            return "healthy"
        }
        let currentTime = now?.date ?? Date()
        if let successful = lastSuccessfulAt {
            if attempted.date > successful.date {
                return "degraded"
            }
            if currentTime.timeIntervalSince(successful.date) > 86400 {
                return "stale"
            }
            return "healthy"
        }
        return "degraded"
    }
}
