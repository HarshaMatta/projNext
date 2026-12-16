import Foundation

package struct StoredOutbox: Equatable, Codable, Sendable {
    package var item: OutboxItem
    package let affectedIds: Set<String>
    package let order: Int64
}

package struct RepositoryState: Sendable {
    package let binding: WorkspaceBinding
    package var entities: [String: CachedEntity] = [:]
    package var identities: [String: EntityKind] = [:]
    package var outbox: [String: StoredOutbox] = [:]
    package var nextOrder: Int64 = 0
    package var imports: [String: LegacyImportJournal] = [:]
    package var uiActions: [String: TaskUIActionJournal] = [:]
    package var syncCoverage: Set<EntityKind> = [.task]
    package var syncState: SyncCursorState = SyncCursorState()
    package var refusedProposalDecisions: [DomainID: String] = [:]
    package var pendingProposalDecisions: [DomainID: ProposalDecisionType] = [:]
    package var proposals: [String: ProposalRecord] = [:]
    package var connections: [String: ConnectionSummary] = [:]
    package var connectionPreferences: [String: Bool] = [:]
    package init(binding: WorkspaceBinding) { self.binding = binding }

    package var snapshot: RepositorySnapshot {
        RepositorySnapshot(binding: binding, entities: entities.values.sorted { $0.id < $1.id },
                           outbox: outbox.values.sorted { $0.order < $1.order }.map(\.item),
                           actionGroups: uiActions.values.sorted { $0.group.operationId < $1.group.operationId },
                           proposals: proposals.values.sorted { $0.createdAt < $1.createdAt }, syncCoverage: syncCoverage,
                           refusedProposalDecisions: refusedProposalDecisions, pendingProposalDecisions: pendingProposalDecisions, connectionSummaries: fetchConnectionSummaries())
    }

    // A feed or snapshot can observe an accepted create while its receipt is
    // still in backoff. Keep dependants held until the original bytes replay.
    private func awaitsCreateReceipt(_ item: OutboxItem, observed: DomainRecord) -> Bool {
        guard item.state == .pending, item.request.action.creates,
              item.request.entityId == observed.metadata.id, observed.metadata.deletedAt == nil,
              case let .object(details)? = item.lastError else { return false }
        return details["code"] == .string("temporary_server_error") || details["code"] == .string("interrupted_send")
    }

    package mutating func cache(_ records: [DomainRecord]) throws {
        for record in records {
            let meta = record.metadata, key = meta.id.rawValue
            guard meta.workspaceId == binding.workspaceId else { throw RepositoryError.bindingMismatch }
            if let type = identities[key], type != record.kind { throw RepositoryError.identityCollision }
            identities[key] = record.kind
            if var existing = entities[key] {
                if let current = existing.confirmed {
                    if meta.revision < current.metadata.revision { continue }
                    if meta.revision == current.metadata.revision {
                        guard record == current else { throw RepositoryError.inconsistentRevision }
                        continue
                    }
                }
                existing.confirmed = record; existing.localVersion += 1; entities[key] = existing
            } else {
                entities[key] = CachedEntity(id: meta.id, workspaceId: meta.workspaceId, kind: record.kind,
                    confirmed: record, draft: nil, localVersion: 1)
            }
            for entryId in Array(outbox.keys) where outbox[entryId]!.affectedIds.contains(key) {
                if awaitsCreateReceipt(outbox[entryId]!.item, observed: record) { continue }
                outbox[entryId]!.item.state = .conflict
                outbox[entryId]!.item.lastError = .object(["code": .string("revision_conflict"),
                    "entityId": .string(key), "currentRevision": .integer(meta.revision)])
            }
        }
        evictUncoveredOrphanSessions(preserving: Set(records.map { $0.metadata.id.rawValue }))
        reconcileTaskReferences()
        flagSessionCapturesWithoutParent()
        try validateReferences()
        invalidateUIActions()
    }

    package mutating func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        guard request.workspaceId == binding.workspaceId else { throw RepositoryError.bindingMismatch }
        if let existing = outbox.values.first(where: { $0.item.request.mutationId == request.mutationId }) {
            guard existing.item.request == request else { throw RepositoryError.payloadMismatch }
            return existing.item
        }
        guard outbox[entryId.rawValue] == nil else { throw RepositoryError.identityCollision }
        guard nextOrder < Int64.max else { throw RepositoryError.invalidValue("outbox insertion order exhausted") }
        let key = request.entityId.rawValue
        if request.action.entityKind == .task, outbox.values.contains(where: { row in
            guard row.item.request.action.entityKind == .workSession else { return false }
            if case let .session(value)? = entities[row.item.request.entityId.rawValue]?.visibleContent { return value.taskId.rawValue == key }
            return false
        }) { throw RepositoryError.pendingMutationRequiresReconciliation }
        let existing = entities[key]
        if request.action.creates {
            guard identities[key] == nil else { throw RepositoryError.identityCollision }
        } else {
            guard let existing, existing.kind == request.action.entityKind else { throw RepositoryError.missingReference }
            guard existing.importProvenance == nil else { throw RepositoryError.pendingMutationRequiresReconciliation }
            guard !existing.isDeleted else { throw RepositoryError.entityDeleted }
            guard existing.confirmedRevision == request.expectedRevision else { throw RepositoryError.revisionConflict }
        }

        let affected: Set<String> = [key]
        var references: Set<String> = []
        let content: EntityContent
        switch request.action {
        case .createTask:
            let data = request.data!
            try allowed(data, keys: ["title", "descriptionMarkdown", "projectId", "parentId", "due", "priority", "estimateSeconds", "tags", "links", "recurrence"], required: ["title"])
            var fields: JSONObject = ["title": .string(""), "descriptionMarkdown": .string(""), "projectId": .null, "parentId": .null,
                "due": .null, "priority": .null, "estimateSeconds": .null, "spentSeconds": .null, "tags": .array([]), "links": .array([]),
                "status": .string("open"), "completedAt": .null, "sortKey": .string(key), "recurrence": .null]
            fields.merge(data) { _, new in new }; content = .task(try TaskContent(json: fields))
        case .updateTask:
            guard case let .task(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            let data = request.data!
            try allowed(data, keys: TaskContent.keys.subtracting(["status", "completedAt", "recurrence"]).union(["planning"]), required: [], nonempty: true)
            var fields = current.json.merging(data) { _, new in new }
            if let value = data["planning"] {
                guard data.count == 1 else { throw RepositoryError.invalidValue("planning patch") }
                let proposed = try TicketPlanning(json: value.object)
                let original = current.ticketPlanning
                guard current.status == .completed
                    ? (proposed.state == .completed && proposed.remainingSeconds == original.remainingSeconds && proposed.creditBasis == .manual)
                    : (proposed.state != .completed && proposed.creditSeconds == original.creditSeconds && proposed.creditBasis == original.creditBasis)
                else { throw RepositoryError.invalidValue("planning transition") }
            } else if let plan = current.planning, let estimate = data["estimateSeconds"], plan.remainingSeconds == current.estimateSeconds {
                var revised = plan.json
                revised["remainingSeconds"] = estimate
                fields["planning"] = .object(revised)
            }
            content = .task(try TaskContent(json: fields))
        case .completeTask, .reopenTask:
            guard case let .task(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            var fields = current.json; fields["status"] = .string(request.action == .completeTask ? "completed" : "open")
            fields["completedAt"] = .null // Only the server assigns the instant.
            if current.planning != nil {
                let next = try current.ticketPlanning.transitioning(to: request.action == .completeTask ? .completed : .todo,
                                                                   estimate: current.estimateSeconds)
                fields["planning"] = .object(next.json)
            }
            content = .task(try TaskContent(json: fields))
        case .createProject:
            let data = request.data!; try allowed(data, keys: ProjectContent.keys, required: ["title"])
            let fields: JSONObject = ["title": .string(""), "notesMarkdown": .string(""), "palette": .null]
            content = .project(try ProjectContent(json: fields.merging(data) { _, new in new }))
        case .updateProject:
            guard case let .project(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            let data = request.data!; try allowed(data, keys: ProjectContent.keys.union(["planning"]), required: [], nonempty: true)
            if data["planning"] != nil && data.count != 1 { throw RepositoryError.invalidValue("planning patch") }
            content = .project(try ProjectContent(json: current.json.merging(data) { _, new in new }))
        case .createSession:
            let data = request.data!; try data.keysExactly(SessionContent.keys)
            let session = try SessionContent(json: data)
            guard case .resolved = session.timing else { throw RepositoryError.unsupportedOperation("legacy session creation requires import") }
            content = .session(session); references.insert(session.taskId.rawValue)
        case .updateSession:
            guard case let .session(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            let data = request.data!; try data.keysExactly(["timing"])
            let session = try SessionContent(json: current.json.merging(data) { _, new in new })
            guard case .resolved = session.timing else { throw RepositoryError.unsupportedOperation("legacy session mutation requires import") }
            content = .session(session); references.insert(session.taskId.rawValue)
        case .deleteTask:
            guard case let .task(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            content = .task(current)
        case .deleteProject:
            guard case let .project(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            let data = request.data!
            try data.keysExactly(["impactHash", "taskDisposition"])
            guard try data.text("taskDisposition") == "move_to_inbox" || data.text("taskDisposition") == "trash_tasks",
                  !entities.values.contains(where: { entity in
                      if case let .task(task) = entity.visibleContent { return !entity.isDeleted && task.projectId == request.entityId }
                      return false
                  }) else { throw RepositoryError.unsupportedOperation("project members require structural review") }
            content = .project(current)
        case .deleteSession:
            guard case let .session(current) = existing!.visibleContent else { throw RepositoryError.missingReference }
            content = .session(current); references.insert(current.taskId.rawValue)
        }
        // Preserve immutable server preconditions: NX-022 must explicitly reconcile/rebase causal edits.
        guard !outbox.values.contains(where: { !$0.affectedIds.isDisjoint(with: affected) }) else {
            throw RepositoryError.pendingMutationRequiresReconciliation
        }
        if !request.action.creates { guard existing!.draft == nil else { throw RepositoryError.pendingMutationRequiresReconciliation } }
        try guardStage(request, content: content, existing: existing, affected: affected)
        identities[key] = request.action.entityKind
        entities[key] = CachedEntity(id: request.entityId, workspaceId: binding.workspaceId, kind: request.action.entityKind,
            confirmed: existing?.confirmed, draft: content, localVersion: (existing?.localVersion ?? 0) + 1)
        for parent in references {
            guard var task = entities[parent], task.kind == .task, !task.isDeleted else { throw RepositoryError.missingReference }
            guard task.importProvenance == nil, task.confirmed == nil || task.draft == nil else { throw RepositoryError.pendingMutationRequiresReconciliation }
            task.localVersion += 1; entities[parent] = task
        }
        try validateReferences()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let item = OutboxItem(clientEntryId: entryId, request: request, requestBytes: try encoder.encode(request),
            clientCreatedAt: createdAt, state: .pending, attempts: 0, lastError: nil)
        outbox[entryId.rawValue] = StoredOutbox(item: item, affectedIds: affected, order: nextOrder); nextOrder += 1
        return item
    }

    package mutating func resolveConflict(entryId: DomainID, reviewedRevision: Int64, decision: TaskConflictDecision) throws {
        guard var row = outbox[entryId.rawValue] else { throw RepositoryError.invalidTransition }
        if case .retryProjectCreation = decision {
            // Recheck the reviewed state in the write transaction. A colliding
            // server identity must never inherit a local project's tickets.
            guard reviewedRevision == 0, row.item.isRejectedProjectCreation,
                  let entity = entities[row.item.request.entityId.rawValue],
                  entity.confirmed == nil, case .project? = entity.draft else {
                throw RepositoryError.invalidTransition
            }
            row.item.state = .pending
            row.item.lastError = nil
            outbox[entryId.rawValue] = row
            return
        }
        let request = row.item.request
        let key = request.entityId.rawValue
        if case .retryAfterPermission = decision {
            // Never turn a permission retry into a rebase. The server checks
            // access again using the same mutation ID, bytes and precondition.
            guard row.item.state == .permissionRequired,
                  reviewedRevision == request.expectedRevision,
                  let entity = entities[key], !entity.isDeleted,
                  entity.kind == request.action.entityKind,
                  (entity.confirmedRevision ?? 0) == reviewedRevision,
                  !request.action.creates || entity.draft != nil else {
                throw RepositoryError.invalidTransition
            }
            row.item.state = .pending
            row.item.lastError = nil
            outbox[entryId.rawValue] = row
            return
        }
        if row.item.state == .permissionRequired {
            guard case .discard = decision else { throw RepositoryError.invalidTransition }
        } else if row.item.state != .conflict { throw RepositoryError.invalidTransition }
        if request.action.creates, case .discard = decision,
           reviewedRevision == 0, let entity = entities[key], entity.confirmed == nil {
            outbox.removeValue(forKey: entryId.rawValue)
            entities.removeValue(forKey: key)
            if request.action == .createProject { flagTaskCapturesMissingReferences(discardedProject: request.entityId) }
            flagSessionCapturesWithoutParent(discardedTask: request.action == .createTask ? request.entityId : nil)
            try validateReferences()
            invalidateUIActions()
            return
        }
        if row.item.hasUnavailableProject || row.item.hasUnavailableParent || row.item.hasUnavailableSessionTask || row.item.wasRemovedFromSnapshot, entities[key] == nil, reviewedRevision == 0,
           case .discard = decision {
            outbox.removeValue(forKey: entryId.rawValue)
            invalidateUIActions()
            return
        }
        guard row.affectedIds == [key], var entity = entities[key], let current = entity.confirmed,
              current.metadata.revision == reviewedRevision, request.action.entityKind == current.kind else {
            throw RepositoryError.revisionConflict
        }
        outbox.removeValue(forKey: entryId.rawValue)
        entity.draft = nil
        entity.localVersion += 1
        entities[key] = entity
        switch decision {
        case .retryProjectCreation, .retryAfterPermission:
            throw RepositoryError.invalidTransition
        case .discard:
            if request.action == .createProject {
                // Keep the dependent bytes for review instead of sending them
                // to the unrelated server project after a collision.
                flagTaskCapturesMissingReferences(discardedProject: request.entityId)
                flagSessionCapturesWithoutParent()
            }
            if request.action == .createTask {
                // A colliding canonical task does not own the discarded draft's sessions.
                flagSessionCapturesWithoutParent(discardedTask: request.entityId)
            }
            try validateReferences()
            invalidateUIActions()
        case let .reapply(mutationId, newEntryId, createdAt):
            guard !entity.isDeleted else { throw RepositoryError.entityDeleted }
            guard [.updateTask, .completeTask, .reopenTask, .updateProject, .updateSession].contains(request.action),
                  reviewedRevision > request.expectedRevision,
                  mutationId != request.mutationId, newEntryId != entryId,
                  !outbox.values.contains(where: { $0.item.request.mutationId == mutationId }) else {
                throw RepositoryError.invalidTransition
            }
            let replacement = try MutationRequest(mutationId: mutationId, workspaceId: binding.workspaceId,
                entityId: request.entityId, action: request.action.rawValue, expectedRevision: reviewedRevision, data: request.data)
            _ = try stage(replacement, entryId: newEntryId, createdAt: createdAt)
        }
    }

    package mutating func transition(_ id: DomainID, to next: OutboxState, error: JSONValue?) throws {
        guard var row = outbox[id.rawValue] else { throw RepositoryError.entryNotFound }
        let current = row.item.state
        switch (current, next) {
        case (.pending, .inFlight):
            // The retry count is diagnostic. Keep a saturated persisted value
            // usable without wrapping it or making the original request unsendable.
            if row.item.attempts < Int64.max { row.item.attempts += 1 }
        case (.inFlight, .pending): break
        case (.pending, .conflict), (.inFlight, .conflict), (.pending, .permissionRequired), (.inFlight, .permissionRequired): break
        case (.conflict, .pending), (.permissionRequired, .pending): throw RepositoryError.pendingMutationRequiresReconciliation
        default: throw RepositoryError.invalidTransition
        }
        if let error { _ = try error.object }
        row.item.state = next; row.item.lastError = error; outbox[id.rawValue] = row
    }

    package mutating func recoverUncertainSends() -> Bool {
        var changed = false
        for key in Array(outbox.keys) where outbox[key]!.item.state == .inFlight {
            outbox[key]!.item.state = .pending
            outbox[key]!.item.lastError = .object(["code": .string("interrupted_send")])
            changed = true
        }
        return changed
    }

    package mutating func acknowledgeReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) throws {
        guard let stored = outbox[entryId.rawValue] else { throw RepositoryError.entryNotFound }
        guard stored.item.request.mutationId == receipt.mutationId,
              stored.item.request.entityId == receipt.entityId,
              stored.item.request.action == receipt.action else {
            throw RepositoryError.payloadMismatch
        }
        outbox.removeValue(forKey: entryId.rawValue)
        let key = receipt.entityId.rawValue
        if let confirmedRecord {
            let meta = confirmedRecord.metadata
            guard meta.workspaceId == binding.workspaceId, meta.id == receipt.entityId else {
                throw RepositoryError.bindingMismatch
            }
            guard meta.revision == receipt.afterRevision else {
                throw RepositoryError.inconsistentRevision
            }
            try cache([confirmedRecord])
        } else if var entity = entities[key] {
            if let current = entity.confirmed {
                let meta = current.metadata
                var metaJson = meta.json
                metaJson["revision"] = .integer(receipt.afterRevision)
                let updatedMeta = try RecordMetadata(json: metaJson)
                let updated: DomainRecord
                switch current {
                case let .task(t):
                    updated = .task(TaskRecord(metadata: updatedMeta, content: t.content, fieldStates: t.fieldStates))
                case let .project(p):
                    updated = .project(ProjectRecord(metadata: updatedMeta, content: p.content))
                case let .session(s):
                    updated = .session(WorkSessionRecord(metadata: updatedMeta, content: s.content))
                }
                entity.confirmed = updated
            } else if let draft = entity.draft {
                let now = Instant.now()
                let meta = RecordMetadata(
                    id: receipt.entityId,
                    workspaceId: binding.workspaceId,
                    revision: receipt.afterRevision,
                    createdAt: now,
                    updatedAt: now
                )
                let confirmedRecord: DomainRecord
                switch draft {
                case let .task(content):
                    confirmedRecord = .task(TaskRecord(metadata: meta, content: content))
                case let .project(content):
                    confirmedRecord = .project(ProjectRecord(metadata: meta, content: content))
                case let .session(content):
                    confirmedRecord = .session(WorkSessionRecord(metadata: meta, content: content))
                }
                entity.confirmed = confirmedRecord
            }
            entity.localVersion += 1
            entities[key] = entity
        }
        let stillAffected = outbox.values.contains { $0.affectedIds.contains(key) }
        if !stillAffected, var entity = entities[key] {
            entity.draft = nil
            entities[key] = entity
        }
        invalidateUIActions()
    }

    package mutating func acknowledgeCanonical(entryId: DomainID, receipt: MutationReceipt, records: [DomainRecord]) throws {
        guard let item = outbox[entryId.rawValue]?.item,
              item.request.mutationId == receipt.mutationId, item.request.entityId == receipt.entityId,
              item.request.action == receipt.action, item.request.expectedRevision == receipt.beforeRevision,
              receipt.afterRevision == receipt.beforeRevision + 1,
              let target = records.first(where: { $0.metadata.id == receipt.entityId }),
              target.kind == item.request.action.entityKind, target.metadata.revision == receipt.afterRevision,
              !item.request.action.creates || target.metadata.deletedAt == nil,
              Set(records.map { $0.metadata.id }).count == records.count else { throw RepositoryError.payloadMismatch }
        outbox.removeValue(forKey: entryId.rawValue)
        if var entity = entities[receipt.entityId.rawValue] { entity.draft = nil; entities[receipt.entityId.rawValue] = entity }
        // Older committed receipts can still be retried after content negotiation.
        // The original event predates planning. Preserve newer compatible content
        // at the same revision and still reject any difference in the base record.
        try cache(records.map { record in
            guard let current = entities[record.metadata.id.rawValue]?.confirmed, current.metadata == record.metadata else { return record }
            switch (record, current) {
            case let (.task(legacy), .task(upgraded))
                where legacy.content.planning == nil && upgraded.content.planning != nil
                    && legacy.fieldStates == upgraded.fieldStates
                    && legacy.content.json == upgraded.content.json.filter({ $0.key != "planning" }):
                return current
            case let (.project(legacy), .project(upgraded))
                where legacy.content.planning == nil && upgraded.content.planning != nil
                    && legacy.content.json == upgraded.content.json.filter({ $0.key != "planning" }):
                return current
            default:
                return record
            }
        })
    }

    package mutating func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant, coverage: Set<EntityKind> = [.task]) throws {
        guard !coverage.isEmpty, Set(records.map { $0.metadata.id }).count == records.count else { throw RepositoryError.invalidValue("snapshot coverage or duplicate identity") }
        for record in records {
            guard coverage.contains(record.kind) else { throw RepositoryError.invalidValue("record outside snapshot coverage") }
            guard record.metadata.workspaceId == binding.workspaceId else { throw RepositoryError.bindingMismatch }
            if let kind = identities[record.metadata.id.rawValue], kind != record.kind { throw RepositoryError.identityCollision }
        }
        syncCoverage = coverage
        let recordIds = Set(records.map { $0.metadata.id.rawValue })
        let pendingAffected = Set(outbox.values.flatMap(\.affectedIds))
        for (id, entity) in entities where coverage.contains(entity.kind) && !recordIds.contains(id) {
            // A local capture has no server version to revoke. An omitted confirmed task
            // must disappear even when an uncertain edit still needs reconciliation.
            if entity.confirmed == nil && pendingAffected.contains(id) { continue }
            entities.removeValue(forKey: id)
            if pendingAffected.contains(id) {
                for key in outbox.keys where outbox[key]!.affectedIds.contains(id) {
                    let isTask = entity.kind == .task
                    outbox[key]!.item.state = isTask ? .permissionRequired : .conflict
                    outbox[key]!.item.lastError = .object(["code": .string(isTask ? "task_outside_snapshot" : "entity_outside_snapshot")])
                }
            }
        }
        for record in records {
            let key = record.metadata.id.rawValue
            identities[key] = record.kind
            if var existing = entities[key] {
                existing.confirmed = record
                existing.localVersion += 1
                entities[key] = existing
            } else {
                entities[key] = CachedEntity(id: record.metadata.id, workspaceId: record.metadata.workspaceId,
                    kind: record.kind, confirmed: record, draft: nil, localVersion: 1)
            }
        }
        for entryId in Array(outbox.keys) {
            let item = outbox[entryId]!
            for affectedId in [item.item.request.entityId.rawValue] {
                if let entity = entities[affectedId], let rev = entity.confirmedRevision {
                    if let observed = entity.confirmed, awaitsCreateReceipt(item.item, observed: observed) { continue }
                    if item.item.request.expectedRevision < rev {
                        outbox[entryId]!.item.state = .conflict
                        outbox[entryId]!.item.lastError = .object([
                            "code": .string("revision_conflict"),
                            "entityId": .string(affectedId),
                            "currentRevision": .integer(rev)
                        ])
                    }
                }
            }
        }
        syncState = SyncCursorState(
            cursor: resumeCursor,
            cursorAcquiredAt: acquiredAt,
            lastAttemptedAt: syncState.lastAttemptedAt,
            lastSuccessfulAt: acquiredAt
        )
        evictUncoveredOrphanSessions()
        reconcileTaskReferences()
        flagSessionCapturesWithoutParent()
        try validateReferences()
        invalidateUIActions()
    }

    // A task-only feed cannot report the removal of a previously cached
    // session. Drop that local projection when its parent leaves the scope,
    // retaining identity and exact queued bytes for explicit review.
    private mutating func evictUncoveredOrphanSessions(preserving incoming: Set<String> = []) {
        guard syncCoverage.contains(.task), !syncCoverage.contains(.workSession) else { return }
        let orphanIds = entities.compactMap { id, entity -> String? in
            guard !incoming.contains(id), !entity.isDeleted, case let .session(session)? = entity.confirmed,
                  entities[session.content.taskId.rawValue]?.isDeleted != false else { return nil }
            return id
        }
        guard !orphanIds.isEmpty else { return }
        let removed = Set(orphanIds)
        for id in removed { entities.removeValue(forKey: id) }
        for entry in outbox.keys where !outbox[entry]!.affectedIds.isDisjoint(with: removed) {
            outbox[entry]!.item.state = .conflict
            outbox[entry]!.item.lastError = .object(["code": .string("entity_outside_snapshot")])
        }
    }

    private mutating func reconcileTaskReferences() {
        // A draft includes the old membership even for a title-only edit. If
        // the server moved the task, show its canonical location. The original
        // request stays in conflict for explicit review, never applied silently.
        for row in outbox.values where row.item.state == .conflict {
            let key = row.item.request.entityId.rawValue
            guard var entity = entities[key], case let .task(draft)? = entity.draft,
                  case let .task(current)? = entity.confirmed,
                  draft.projectId != current.content.projectId || draft.parentId != current.content.parentId else { continue }
            entity.draft = nil
            entity.localVersion += 1
            entities[key] = entity
        }
        flagTaskCapturesMissingReferences()
    }

    private mutating func flagTaskCapturesMissingReferences(discardedProject: DomainID? = nil) {
        // Removing a draft can invalidate another queued child regardless of outbox order.
        var removed: Bool
        repeat {
            removed = false
            for entryId in Array(outbox.keys) {
                guard var entry = outbox[entryId], entry.item.request.action == .createTask else { continue }
                let id = entry.item.request.entityId.rawValue
                guard let task = entities[id], task.confirmed == nil,
                      case let .task(content) = task.draft else { continue }
                let code: String
                if let project = content.projectId,
                   project == discardedProject || entities[project.rawValue]?.isDeleted != false {
                    code = "task_project_unavailable"
                } else if let parent = content.parentId, entities[parent.rawValue]?.isDeleted != false {
                    code = "task_parent_unavailable"
                } else {
                    continue
                }
                entities.removeValue(forKey: id)
                entry.item.state = .conflict
                entry.item.lastError = .object(["code": .string(code)])
                outbox[entryId] = entry
                removed = true
            }
        } while removed
    }

    private mutating func flagSessionCapturesWithoutParent(discardedTask: DomainID? = nil) {
        for entryId in Array(outbox.keys) {
            guard var entry = outbox[entryId], entry.item.request.action == .createSession else { continue }
            let sessionId = entry.item.request.entityId.rawValue
            guard let session = entities[sessionId], session.confirmed == nil,
                  case let .session(content) = session.draft else { continue }
            if content.taskId != discardedTask, let task = entities[content.taskId.rawValue], task.kind == .task, !task.isDeleted { continue }

            // Keep the original capture in the outbox for review and remove its invalid projection.
            entities.removeValue(forKey: sessionId)
            entry.item.state = .conflict
            entry.item.lastError = .object(["code": .string("session_task_unavailable")])
            outbox[entryId] = entry
        }
    }

    package mutating func updateSyncCursor(_ cursor: String, acquiredAt: Instant) {
        syncState = SyncCursorState(
            cursor: cursor,
            cursorAcquiredAt: acquiredAt,
            lastAttemptedAt: syncState.lastAttemptedAt,
            lastSuccessfulAt: acquiredAt
        )
    }

    package mutating func recordSyncAttempt(at: Instant, success: Bool) {
        syncState = SyncCursorState(
            cursor: syncState.cursor,
            cursorAcquiredAt: syncState.cursorAcquiredAt,
            lastAttemptedAt: at,
            lastSuccessfulAt: success ? at : syncState.lastSuccessfulAt
        )
    }

    package mutating func createSession(
        taskId: DomainID,
        timing: SessionTiming,
        sessionId: DomainID,
        entryId: DomainID,
        createdAt: Instant
    ) throws -> OutboxItem {
        guard let taskEntity = entities[taskId.rawValue], taskEntity.kind == .task, !taskEntity.isDeleted else {
            throw RepositoryError.missingReference
        }
        let data: JSONObject = [
            "taskId": .string(taskId.rawValue),
            "timing": .object(timing.json)
        ]
        let request = try MutationRequest(
            mutationId: entryId,
            workspaceId: binding.workspaceId,
            entityId: sessionId,
            action: "create_session",
            expectedRevision: 0,
            data: data
        )
        return try stage(request, entryId: entryId, createdAt: createdAt)
    }

    package mutating func updateSession(
        sessionId: DomainID,
        timing: SessionTiming,
        entryId: DomainID,
        createdAt: Instant
    ) throws -> OutboxItem {
        guard let sessionEntity = entities[sessionId.rawValue], sessionEntity.kind == .workSession, !sessionEntity.isDeleted else {
            throw RepositoryError.missingReference
        }
        let data: JSONObject = [
            "timing": .object(timing.json)
        ]
        let request = try MutationRequest(
            mutationId: entryId,
            workspaceId: binding.workspaceId,
            entityId: sessionId,
            action: "update_session",
            expectedRevision: max(1, sessionEntity.confirmedRevision ?? 1),
            data: data
        )
        return try stage(request, entryId: entryId, createdAt: createdAt)
    }

    package mutating func deleteSession(
        sessionId: DomainID,
        entryId: DomainID,
        createdAt: Instant
    ) throws -> OutboxItem {
        guard let sessionEntity = entities[sessionId.rawValue], sessionEntity.kind == .workSession, !sessionEntity.isDeleted else {
            throw RepositoryError.missingReference
        }
        let request = try MutationRequest(
            mutationId: entryId,
            workspaceId: binding.workspaceId,
            entityId: sessionId,
            action: "delete_session",
            expectedRevision: max(1, sessionEntity.confirmedRevision ?? 1),
            data: nil
        )
        return try stage(request, entryId: entryId, createdAt: createdAt)
    }

    package mutating func completeRecurringTask(
        taskId: DomainID,
        completedAt: Instant,
        nextTaskId: DomainID,
        ruleParameters: RecurrenceRuleParameters?,
        completeEntryId: DomainID,
        createEntryId: DomainID,
        createdAt: Instant
    ) throws -> RecurrenceNextResult {
        guard let taskEntity = entities[taskId.rawValue], case let .task(currentTask) = taskEntity.visibleContent, !taskEntity.isDeleted else {
            throw RepositoryError.missingReference
        }
        guard currentTask.status == .open else {
            throw RepositoryError.invalidValue("task is already completed")
        }
        guard let recurrence = currentTask.recurrence else {
            throw RepositoryError.invalidValue("task has no recurrence")
        }

        let nextResult = try RecurrenceRuleEngine.calculateNext(
            currentDue: currentTask.due,
            recurrence: recurrence,
            completedAt: completedAt,
            ruleParameters: ruleParameters
        )

        let completeRequest = try MutationRequest(
            mutationId: completeEntryId,
            workspaceId: binding.workspaceId,
            entityId: taskId,
            action: "complete_task",
            expectedRevision: max(1, taskEntity.confirmedRevision ?? 1),
            data: nil
        )
        _ = try stage(completeRequest, entryId: completeEntryId, createdAt: createdAt)

        let nextData: JSONObject = [
            "title": .string(currentTask.title),
            "descriptionMarkdown": .string(currentTask.descriptionMarkdown),
            "projectId": optionalJSON(currentTask.projectId) { .string($0.rawValue) },
            "parentId": optionalJSON(currentTask.parentId) { .string($0.rawValue) },
            "due": .object(nextResult.nextDue.json),
            "priority": optionalJSON(currentTask.priority) { .string($0.rawValue) },
            "estimateSeconds": optionalJSON(currentTask.estimateSeconds) { .integer($0) },
            "tags": .array(currentTask.tags.map(JSONValue.string)),
            "links": .array(currentTask.links.map(JSONValue.string)),
            "recurrence": .object(nextResult.nextMembership.json)
        ]
        let createRequest = try MutationRequest(
            mutationId: createEntryId,
            workspaceId: binding.workspaceId,
            entityId: nextTaskId,
            action: "create_task",
            expectedRevision: 0,
            data: nextData
        )
        _ = try stage(createRequest, entryId: createEntryId, createdAt: createdAt)

        return nextResult
    }

    private func allowed(_ data: JSONObject, keys: Set<String>, required: Set<String>, nonempty: Bool = false) throws {
        guard Set(data.keys).isSubset(of: keys), required.isSubset(of: Set(data.keys)), !nonempty || !data.isEmpty else {
            throw RepositoryError.invalidValue("mutation fields")
        }
    }

    package func validateReferences() throws {
        for entity in entities.values where !entity.isDeleted {
            switch entity.visibleContent {
            case let .task(task):
                if let project = task.projectId {
                    guard let target = entities[project.rawValue], target.kind == .project, !target.isDeleted else { throw RepositoryError.missingReference }
                }
                var visited: Set<String> = [entity.id.rawValue], parent = task.parentId
                while let id = parent {
                    guard visited.insert(id.rawValue).inserted, let target = entities[id.rawValue], target.kind == .task,
                          !target.isDeleted, case let .task(content) = target.visibleContent else { throw RepositoryError.missingReference }
                    parent = content.parentId
                }
            case let .session(session):
                guard let target = entities[session.taskId.rawValue], target.kind == .task, !target.isDeleted else { throw RepositoryError.missingReference }
            case .project: break
            }
        }
    }

    package mutating func recordProposal(_ proposal: ProposalRecord) {
        proposals[proposal.id.rawValue] = proposal
    }

    package func fetchProposals(status: ProposalStatus?) -> [ProposalRecord] {
        proposals.values
            .filter { status == nil || $0.status == status }
            .sorted { $0.createdAt < $1.createdAt }
    }

    package mutating func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) throws -> MutationReceipt {
        guard var proposal = proposals[id.rawValue] else {
            throw RepositoryError.missingReference
        }
        guard proposal.status == .pending else {
            throw RepositoryError.invalidTransition
        }

        let newStatus: ProposalStatus = (decision == .accept ? .accepted : .rejected)
        let nowInstant = Instant.now()

        proposal = ProposalRecord(
            id: proposal.id,
            workspaceId: proposal.workspaceId,
            revision: proposal.revision + 1,
            planId: proposal.planId,
            payloadSha256: proposal.payloadSha256,
            targetEntityIds: proposal.targetEntityIds,
            sourceReferenceIds: proposal.sourceReferenceIds,
            sourceConnectionId: proposal.sourceConnectionId,
            sourceTitle: proposal.sourceTitle,
            status: newStatus,
            reviewReasons: proposal.reviewReasons,
            diffs: proposal.diffs,
            createdAt: proposal.createdAt,
            decisionAt: nowInstant,
            approvedByUserId: decision == .accept ? "owner" : nil
        )
        proposals[id.rawValue] = proposal

        if decision == .accept {
            for targetId in proposal.targetEntityIds {
                if let entity = entities[targetId.rawValue], case let .task(task) = entity.visibleContent {
                    var updatedFields = task.json
                    var newFieldStates: [FieldState] = []
                    if case let .task(tr) = entity.confirmed {
                        newFieldStates = tr.fieldStates
                    }
                    for diff in proposal.diffs {
                        if let proposed = diff.proposedValue {
                            updatedFields[diff.field.rawValue] = proposed
                            if let idx = newFieldStates.firstIndex(where: { $0.field == diff.field }) {
                                newFieldStates[idx] = FieldState(field: diff.field, lastWriterKind: .assistant, lastMutationId: mutationId, isProtected: true, protectedAt: nowInstant)
                            } else {
                                newFieldStates.append(FieldState(field: diff.field, lastWriterKind: .assistant, lastMutationId: mutationId, isProtected: true, protectedAt: nowInstant))
                            }
                        }
                    }
                    let updatedTask = TaskRecord(
                        metadata: RecordMetadata(
                            id: targetId,
                            workspaceId: binding.workspaceId,
                            revision: (entity.confirmedRevision ?? 0) + 1,
                            createdAt: entity.confirmed?.metadata.createdAt ?? nowInstant,
                            updatedAt: nowInstant
                        ),
                        content: try TaskContent(json: updatedFields),
                        fieldStates: newFieldStates
                    )
                    try cache([.task(updatedTask)])
                }
            }
        }

        return MutationReceipt(
            receiptId: try DomainID("rcpt:\(mutationId.rawValue)"),
            mutationId: mutationId,
            entityId: id,
            action: .updateTask,
            beforeRevision: proposal.revision,
            afterRevision: proposal.revision + 1,
            sequence: nextOrder
        )
    }

    package func fetchConnectionSummaries() -> [ConnectionSummary] {
        if !connections.isEmpty {
            return connections.values.map { conn in
                ConnectionSummary(
                    connectionId: conn.connectionId,
                    title: conn.title,
                    provider: conn.provider,
                    capabilities: conn.capabilities,
                    isHostManaged: conn.isHostManaged,
                    lastAttemptedAt: conn.lastAttemptedAt,
                    lastSuccessfulAt: conn.lastSuccessfulAt,
                    healthStatus: ReconciliationEngine.evaluateConnectionHealth(lastAttemptedAt: conn.lastAttemptedAt, lastSuccessfulAt: conn.lastSuccessfulAt),
                    autoAddPreference: connectionPreferences[conn.connectionId.rawValue] ?? conn.autoAddPreference
                )
            }.sorted { $0.title < $1.title }
        }

        let chatgptId = try! DomainID("conn:chatgpt")
        let museId = try! DomainID("conn:muse")
        let now = Instant.now()

        return [
            ConnectionSummary(
                connectionId: chatgptId,
                title: "ChatGPT Custom Actions",
                provider: "chatgpt",
                capabilities: ["read", "routine_write", "submit_proposals"],
                isHostManaged: true,
                lastAttemptedAt: syncState.lastAttemptedAt,
                lastSuccessfulAt: syncState.lastSuccessfulAt,
                healthStatus: ReconciliationEngine.evaluateConnectionHealth(lastAttemptedAt: syncState.lastAttemptedAt, lastSuccessfulAt: syncState.lastSuccessfulAt, now: now),
                autoAddPreference: connectionPreferences[chatgptId.rawValue] ?? true
            ),
            ConnectionSummary(
                connectionId: museId,
                title: "Meta Muse Tracker",
                provider: "muse",
                capabilities: ["read", "routine_write", "submit_proposals"],
                isHostManaged: false,
                lastAttemptedAt: syncState.lastAttemptedAt,
                lastSuccessfulAt: syncState.lastSuccessfulAt,
                healthStatus: ReconciliationEngine.evaluateConnectionHealth(lastAttemptedAt: syncState.lastAttemptedAt, lastSuccessfulAt: syncState.lastSuccessfulAt, now: now),
                autoAddPreference: connectionPreferences[museId.rawValue] ?? false
            )
        ].sorted { $0.title < $1.title }
    }

    package mutating func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) {
        connectionPreferences[connectionId.rawValue] = autoAdd
        if let conn = connections[connectionId.rawValue] {
            connections[connectionId.rawValue] = ConnectionSummary(
                connectionId: conn.connectionId,
                title: conn.title,
                provider: conn.provider,
                capabilities: conn.capabilities,
                isHostManaged: conn.isHostManaged,
                lastAttemptedAt: conn.lastAttemptedAt,
                lastSuccessfulAt: conn.lastSuccessfulAt,
                healthStatus: conn.healthStatus,
                autoAddPreference: autoAdd
            )
        }
    }

    package mutating func resolveDeadlineConflict(
        taskId: DomainID,
        chosenDeadline: DueValue?,
        expectedRevision: Int64,
        mutationId: DomainID,
        entryId: DomainID,
        createdAt: Instant
    ) throws -> OutboxItem {
        guard let entity = entities[taskId.rawValue] else {
            throw RepositoryError.missingReference
        }
        guard entity.confirmedRevision == expectedRevision else {
            throw RepositoryError.revisionConflict
        }

        var patch: JSONObject = [:]
        patch["due"] = chosenDeadline.map { .object($0.json) } ?? .null

        let request = try MutationRequest(
            mutationId: mutationId,
            workspaceId: binding.workspaceId,
            entityId: taskId,
            action: "update_task",
            expectedRevision: expectedRevision,
            data: patch
        )

        let item = try stage(request, entryId: entryId, createdAt: createdAt)

        for (propId, prop) in proposals where prop.targetEntityIds.contains(taskId) && prop.status == .pending {
            proposals[propId] = ProposalRecord(
                id: prop.id,
                workspaceId: prop.workspaceId,
                revision: prop.revision + 1,
                planId: prop.planId,
                payloadSha256: prop.payloadSha256,
                targetEntityIds: prop.targetEntityIds,
                sourceReferenceIds: prop.sourceReferenceIds,
                sourceConnectionId: prop.sourceConnectionId,
                sourceTitle: prop.sourceTitle,
                status: .accepted,
                reviewReasons: prop.reviewReasons,
                diffs: prop.diffs,
                createdAt: prop.createdAt,
                decisionAt: createdAt,
                approvedByUserId: "owner"
            )
        }

        return item
    }
}

/// Uses the same domain reducer as SQLite; it is an actual repository, not a replacement parser/model.
public actor InMemoryRepository: TaskConflictResolving, CanonicalSyncRepository, LegacyImportRepository {
    package var state: RepositoryState
    public init(binding: WorkspaceBinding) { state = RepositoryState(binding: binding) }
    public func snapshot() -> RepositorySnapshot { state.snapshot }
    public func cacheConfirmed(_ records: [DomainRecord]) throws {
        var candidate = state; try candidate.cache(records); state = candidate
    }
    @discardableResult public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        var candidate = state; let item = try candidate.stage(request, entryId: entryId, createdAt: createdAt); state = candidate; return item
    }
    public func resolveConflict(entryId: DomainID, reviewedRevision: Int64, decision: TaskConflictDecision) throws {
        var candidate = state
        try candidate.resolveConflict(entryId: entryId, reviewedRevision: reviewedRevision, decision: decision)
        state = candidate
    }
    public func transition(_ entryId: DomainID, to next: OutboxState, error: JSONValue?) throws {
        var candidate = state; try candidate.transition(entryId, to: next, error: error); state = candidate
    }
    public func acknowledgeCanonicalReceipt(entryId: DomainID, receipt: MutationReceipt, records: [DomainRecord]) throws {
        var candidate = state; try candidate.acknowledgeCanonical(entryId: entryId, receipt: receipt, records: records); state = candidate
    }
    public func applyChangesPage(records: [DomainRecord], cursor: String, acquiredAt: Instant) throws {
        var candidate = state; try candidate.cache(records); candidate.updateSyncCursor(cursor, acquiredAt: acquiredAt); state = candidate
    }
    public func resetCoveredSnapshot(records: [DomainRecord], coverage: Set<EntityKind>, resumeCursor: String, acquiredAt: Instant) throws {
        var candidate = state; try candidate.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt, coverage: coverage); state = candidate
    }
    public func fetchSyncState() -> SyncCursorState { state.syncState }
    public func saveSyncCursor(_ cursor: String, acquiredAt: Instant) {
        state.updateSyncCursor(cursor, acquiredAt: acquiredAt)
    }
    public func recordSyncAttempt(at: Instant, success: Bool) {
        state.recordSyncAttempt(at: at, success: success)
    }
    public func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) throws {
        var candidate = state
        try candidate.acknowledgeReceipt(entryId: entryId, receipt: receipt, confirmedRecord: confirmedRecord)
        state = candidate
    }
    public func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) throws {
        var candidate = state
        try candidate.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt)
        state = candidate
    }

    @discardableResult
    public func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        var candidate = state
        let item = try candidate.createSession(taskId: taskId, timing: timing, sessionId: sessionId, entryId: entryId, createdAt: createdAt)
        state = candidate
        return item
    }

    @discardableResult
    public func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        var candidate = state
        let item = try candidate.updateSession(sessionId: sessionId, timing: timing, entryId: entryId, createdAt: createdAt)
        state = candidate
        return item
    }

    @discardableResult
    public func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        var candidate = state
        let item = try candidate.deleteSession(sessionId: sessionId, entryId: entryId, createdAt: createdAt)
        state = candidate
        return item
    }

    @discardableResult
    public func completeRecurringTask(
        taskId: DomainID,
        completedAt: Instant,
        nextTaskId: DomainID,
        ruleParameters: RecurrenceRuleParameters?,
        completeEntryId: DomainID,
        createEntryId: DomainID,
        createdAt: Instant
    ) throws -> RecurrenceNextResult {
        var candidate = state
        let result = try candidate.completeRecurringTask(
            taskId: taskId,
            completedAt: completedAt,
            nextTaskId: nextTaskId,
            ruleParameters: ruleParameters,
            completeEntryId: completeEntryId,
            createEntryId: createEntryId,
            createdAt: createdAt
        )
        state = candidate
        return result
    }

    public func fetchProposals(status: ProposalStatus?) -> [ProposalRecord] {
        state.fetchProposals(status: status)
    }
    public func recordProposal(_ proposal: ProposalRecord) {
        state.recordProposal(proposal)
    }
    public func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) throws -> MutationReceipt {
        var candidate = state
        let receipt = try candidate.decideProposal(id: id, decision: decision, mutationId: mutationId)
        state = candidate
        return receipt
    }
    public func fetchConnectionSummaries() -> [ConnectionSummary] {
        state.fetchConnectionSummaries()
    }
    public func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) {
        state.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
    }
    @discardableResult
    public func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        var candidate = state
        let item = try candidate.resolveDeadlineConflict(taskId: taskId, chosenDeadline: chosenDeadline, expectedRevision: expectedRevision, mutationId: mutationId, entryId: entryId, createdAt: createdAt)
        state = candidate
        return item
    }
}

public extension InMemoryRepository {
    func prepareImport(_ bundle: LegacyImportBundle) throws -> LegacyImportJournal {
        var candidate = state; let result = try candidate.prepareImport(bundle); state = candidate; return result
    }
    func inspectImport(_ sessionId: DomainID?) throws -> [LegacyImportJournal] {
        state.imports.values.filter { sessionId == nil || $0.bundle.importSessionId == sessionId }.sorted { $0.bundle.importSessionId < $1.bundle.importSessionId }
    }
    func applyNextImportBatch(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?) throws -> LegacyImportJournal {
        var candidate = state; let result = try candidate.applyImport(sessionId, approvedHash: approvedPreviewSha256, observedManifest: observedManifestSha256)
        state = candidate; return result
    }
    func resumeImport(_ sessionId: DomainID, approvedPreviewSha256: String) throws -> LegacyImportJournal {
        var candidate = state; let result = try candidate.applyImport(sessionId, approvedHash: approvedPreviewSha256, observedManifest: nil, resuming: true)
        state = candidate; return result
    }
    func rollbackImport(_ sessionId: DomainID) throws -> LegacyImportJournal {
        var candidate = state; let result = try candidate.rollbackImport(sessionId); state = candidate; return result
    }
}

extension InMemoryRepository: TaskSessionCaptureRepository {
    public func captureTask(_ task: MutationRequest, taskEntryId: DomainID, session: MutationRequest,
                            sessionEntryId: DomainID, createdAt: Instant) throws {
        var candidate = state
        try candidate.captureTask(task, taskEntryId: taskEntryId, session: session, sessionEntryId: sessionEntryId, createdAt: createdAt)
        state = candidate
    }
}

package extension RepositoryState {
    mutating func captureTask(_ task: MutationRequest, taskEntryId: DomainID, session: MutationRequest,
                             sessionEntryId: DomainID, createdAt: Instant) throws {
        guard task.action == .createTask, session.action == .createSession,
              session.data?["taskId"] == .string(task.entityId.rawValue) else { throw RepositoryError.invalidValue("capture session parent") }
        _ = try stage(task, entryId: taskEntryId, createdAt: createdAt)
        _ = try stage(session, entryId: sessionEntryId, createdAt: createdAt)
    }
}

extension InMemoryRepository: ValidatedWriteRepository {
    public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant,
                      validating check: @escaping @Sendable (RepositorySnapshot) throws -> Void) throws -> OutboxItem {
        try check(state.snapshot)
        return try stage(request, entryId: entryId, createdAt: createdAt)
    }
}
