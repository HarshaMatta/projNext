import Foundation
import GRDB
import NextDomain

/// A caller-selected, single-account/workspace cache. No default app/vault path or network client.
public actor SQLiteRepository: ValidatedWriteRepository, CanonicalSyncRepository, TaskConflictResolving, TaskRepository, LegacyImportRepository, TaskUIActionRepository {
    private let database: DatabaseQueue
    private let binding: WorkspaceBinding
    private let serverAuthoritative: Bool

    public init(databaseURL: URL, binding: WorkspaceBinding) throws {
        try self.init(databaseURL: databaseURL, binding: binding, afterV2Backfill: nil)
    }

    // Internal failure seam runs inside the migration transaction, never in a production caller flow.
    init(databaseURL: URL, binding: WorkspaceBinding,
         serverAuthoritative: Bool = false,
         afterV2Backfill: (@Sendable (Database) throws -> Void)?,
         afterV3Schema: (@Sendable (Database) throws -> Void)? = nil,
         afterV4Schema: (@Sendable (Database) throws -> Void)? = nil,
         afterV5Schema: (@Sendable (Database) throws -> Void)? = nil,
         afterV6Schema: (@Sendable (Database) throws -> Void)? = nil) throws {
        guard databaseURL.isFileURL, !databaseURL.hasDirectoryPath else { throw RepositoryError.invalidValue("database URL") }
        var configuration = Configuration(); configuration.busyMode = .timeout(5)
        let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        // Check the partition before any schema migration can touch a different account's cache.
        try database.read { db in
            if try db.tableExists("next_binding") {
                try Self.requireBinding(db, binding: binding)
            } else {
                let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
                guard tables.isEmpty else { throw RepositoryError.unrecognizedDatabase }
            }
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("next_storage_v1") { db in
            try db.execute(sql: """
                CREATE TABLE next_binding (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1), subject TEXT NOT NULL, workspace_id TEXT NOT NULL
                );
                CREATE TABLE next_identity (id TEXT PRIMARY KEY, kind TEXT NOT NULL);
                CREATE TABLE next_entity (
                    id TEXT PRIMARY KEY REFERENCES next_identity(id), kind TEXT NOT NULL,
                    local_version INTEGER NOT NULL CHECK(local_version > 0), payload BLOB NOT NULL
                );
                CREATE INDEX next_entity_kind ON next_entity(kind);
                CREATE TABLE next_outbox (
                    entry_id TEXT PRIMARY KEY, mutation_id TEXT NOT NULL UNIQUE,
                    ordinal INTEGER NOT NULL UNIQUE, state TEXT NOT NULL,
                    attempts INTEGER NOT NULL CHECK(attempts >= 0), payload BLOB NOT NULL
                );
                CREATE INDEX next_outbox_pending ON next_outbox(state, ordinal);
                """)
        }
        migrator.registerMigration("next_storage_v2") { db in
            try db.execute(sql: """
                CREATE TABLE next_outbox_affected (
                    entry_id TEXT NOT NULL REFERENCES next_outbox(entry_id) ON DELETE CASCADE,
                    entity_id TEXT NOT NULL REFERENCES next_identity(id),
                    PRIMARY KEY(entry_id, entity_id)
                );
                CREATE INDEX next_outbox_affected_entity ON next_outbox_affected(entity_id);
                """)
            // Decode only the historical association set. Do not rewrite outbox payload or request bytes.
            for row in try Row.fetchAll(db, sql: "SELECT entry_id, payload FROM next_outbox ORDER BY ordinal") {
                let stored = try JSONDecoder().decode(StoredOutbox.self, from: row["payload"])
                let entryId: String = row["entry_id"]
                guard entryId == stored.item.clientEntryId.rawValue,
                      stored.affectedIds.contains(stored.item.request.entityId.rawValue) else {
                    throw RepositoryError.invalidValue("outbox associations")
                }
                try Self.saveAssociations(stored, db: db)
            }
            try afterV2Backfill?(db)
        }
        migrator.registerMigration("next_storage_v3") { db in
            try db.execute(sql: """
                CREATE TABLE next_import_session (
                    session_id TEXT PRIMARY KEY, source_key TEXT NOT NULL UNIQUE,
                    source_container_id TEXT NOT NULL UNIQUE, preview_sha256 TEXT NOT NULL,
                    archive BLOB NOT NULL, next_batch INTEGER NOT NULL CHECK(next_batch >= 0), status TEXT NOT NULL
                );
                CREATE TABLE next_import_artifact (
                    artifact_id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES next_import_session(session_id),
                    relative_path TEXT NOT NULL, sha256 TEXT NOT NULL, payload BLOB NOT NULL,
                    UNIQUE(session_id, relative_path)
                );
                CREATE TABLE next_import_record (
                    source_record_id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES next_import_session(session_id),
                    entity_id TEXT NOT NULL UNIQUE, evidence BLOB NOT NULL
                );
                CREATE TABLE next_import_batch (
                    session_id TEXT NOT NULL REFERENCES next_import_session(session_id), ordinal INTEGER NOT NULL,
                    mutation_id TEXT NOT NULL UNIQUE, request_bytes BLOB NOT NULL, PRIMARY KEY(session_id, ordinal)
                );
                CREATE TABLE next_import_provenance (
                    entity_id TEXT PRIMARY KEY REFERENCES next_identity(id), session_id TEXT NOT NULL REFERENCES next_import_session(session_id),
                    source_record_id TEXT NOT NULL REFERENCES next_import_record(source_record_id), payload BLOB NOT NULL
                );
                """)
            try afterV3Schema?(db)
        }
        migrator.registerMigration("next_storage_v4") { db in
            try db.execute(sql: """
                CREATE TABLE next_ui_action (
                    operation_id TEXT PRIMARY KEY, status TEXT NOT NULL, confirmation_sha256 TEXT NOT NULL, payload BLOB NOT NULL
                );
                CREATE TABLE next_ui_action_affected (
                    operation_id TEXT NOT NULL REFERENCES next_ui_action(operation_id), entity_id TEXT NOT NULL REFERENCES next_identity(id),
                    PRIMARY KEY(operation_id, entity_id)
                );
                CREATE INDEX next_ui_action_affected_entity ON next_ui_action_affected(entity_id);
                CREATE TABLE next_ui_action_scope (
                    operation_id TEXT NOT NULL REFERENCES next_ui_action(operation_id), scope_key TEXT NOT NULL,
                    PRIMARY KEY(operation_id, scope_key)
                );
                CREATE INDEX next_ui_action_scope_key ON next_ui_action_scope(scope_key);
                """)
            try afterV4Schema?(db)
        }
        migrator.registerMigration("next_storage_v5") { db in
            try db.execute(sql: """
                CREATE TABLE next_sync_state (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
                    cursor TEXT,
                    cursor_acquired_at TEXT,
                    snapshot_lease_token TEXT,
                    last_sync_attempt_at TEXT,
                    last_sync_success_at TEXT
                );
                CREATE TABLE next_proposal (
                    proposal_id TEXT PRIMARY KEY,
                    workspace_id TEXT NOT NULL,
                    revision INTEGER NOT NULL,
                    plan_id TEXT NOT NULL,
                    payload_sha256 TEXT NOT NULL,
                    status TEXT NOT NULL,
                    source_connection_id TEXT,
                    source_title TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    decision_at TEXT,
                    approved_by_user_id TEXT,
                    payload BLOB NOT NULL
                );
                CREATE TABLE next_connection_preference (
                    connection_id TEXT PRIMARY KEY,
                    auto_add INTEGER NOT NULL DEFAULT 1
                );
                """)
            try afterV5Schema?(db)
        }
        // Early v5 databases recorded the migration after creating only next_sync_state.
        migrator.registerMigration("next_storage_v6") { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS next_proposal (
                    proposal_id TEXT PRIMARY KEY,
                    workspace_id TEXT NOT NULL,
                    revision INTEGER NOT NULL,
                    plan_id TEXT NOT NULL,
                    payload_sha256 TEXT NOT NULL,
                    status TEXT NOT NULL,
                    source_connection_id TEXT,
                    source_title TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    decision_at TEXT,
                    approved_by_user_id TEXT,
                    payload BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS next_connection_preference (
                    connection_id TEXT PRIMARY KEY,
                    auto_add INTEGER NOT NULL DEFAULT 1
                );
                """)
            try afterV6Schema?(db)
        }
        migrator.registerMigration("next_storage_v7") { db in
            try db.execute(sql: """
                CREATE TABLE next_proposal_decision (
                    proposal_id TEXT PRIMARY KEY REFERENCES next_proposal(proposal_id),
                    mutation_id TEXT UNIQUE NOT NULL, decision TEXT NOT NULL,
                    request_bytes BLOB NOT NULL, refusal TEXT
                )
                """)
        }
        migrator.registerMigration("next_storage_v8") { db in
            try db.execute(sql: "ALTER TABLE next_sync_state ADD COLUMN entity_types TEXT NOT NULL DEFAULT '[\"task\"]'")
        }
        try migrator.migrate(database)
        try database.write { db in
            if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_binding") == 0 {
                try db.execute(sql: "INSERT INTO next_binding(singleton, subject, workspace_id) VALUES(1, ?, ?)",
                               arguments: [binding.subject.uuidString, binding.workspaceId.rawValue])
            }
            try Self.requireBinding(db, binding: binding)
            let previous = try Self.load(db, binding: binding)
            var state = previous
            if state.recoverUncertainSends() { try Self.save(state, replacing: previous, db: db) }
        }
        self.database = database; self.binding = binding
        self.serverAuthoritative = serverAuthoritative
    }

    public func snapshot() throws -> RepositorySnapshot {
        let binding = binding
        return try database.read { db in try Self.load(db, binding: binding).snapshot }
    }

    public func cacheConfirmed(_ records: [DomainRecord]) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.cache(records); try Self.save(state, replacing: previous, db: db)
        }
    }

    /// Atomic bootstrap for caller-owned disposable workspaces; reopened drafts/outbox are never replaced.
    public func seedIfEmpty(_ records: [DomainRecord]) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            guard state.entities.isEmpty, state.identities.isEmpty, state.outbox.isEmpty else { return }
            try state.cache(records)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    @discardableResult public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        try stage(request, entryId: entryId, createdAt: createdAt, validating: nil)
    }

    public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant,
                      validating check: @escaping @Sendable (RepositorySnapshot) throws -> Void) throws -> OutboxItem {
        try stage(request, entryId: entryId, createdAt: createdAt, validating: Optional(check))
    }

    private func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant,
                       validating check: (@Sendable (RepositorySnapshot) throws -> Void)?) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            if let check { try check(state.snapshot) }
            let item = try state.stage(request, entryId: entryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db) // Entity, identity registry and exact outbox payload commit together.
            return item
        }
    }

    public func resolveConflict(entryId: DomainID, reviewedRevision: Int64, decision: TaskConflictDecision) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var candidate = previous
            try candidate.resolveConflict(entryId: entryId, reviewedRevision: reviewedRevision, decision: decision)
            try Self.save(candidate, replacing: previous, db: db)
        }
    }

    public func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var candidate = previous
            try candidate.transition(entryId, to: state, error: error); try Self.save(candidate, replacing: previous, db: db)
        }
    }

    public func acknowledgeCanonicalReceipt(entryId: DomainID, receipt: MutationReceipt, records: [DomainRecord]) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.acknowledgeCanonical(entryId: entryId, receipt: receipt, records: records)
            try Self.save(state, replacing: previous, db: db)
        }
    }
    public func applyChangesPage(records: [DomainRecord], cursor: String, acquiredAt: Instant) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.cache(records)
            state.updateSyncCursor(cursor, acquiredAt: acquiredAt); try Self.save(state, replacing: previous, db: db)
        }
    }
    public func resetCoveredSnapshot(records: [DomainRecord], coverage: Set<EntityKind>, resumeCursor: String, acquiredAt: Instant) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt, coverage: coverage)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    public func fetchSyncState() throws -> SyncCursorState {
        let binding = binding
        return try database.read { db in
            try Self.requireBinding(db, binding: binding)
            return try Self.loadSyncMetadata(db).state
        }
    }

    public func saveSyncCursor(_ cursor: String, acquiredAt: Instant) throws {
        let binding = binding
        try database.write { db in
            try Self.requireBinding(db, binding: binding)
            _ = try Self.loadSyncMetadata(db)
            try db.execute(sql: """
                INSERT INTO next_sync_state(singleton, cursor, cursor_acquired_at, last_sync_success_at)
                VALUES (1, ?, ?, ?)
                ON CONFLICT(singleton) DO UPDATE SET cursor=excluded.cursor,
                    cursor_acquired_at=excluded.cursor_acquired_at, last_sync_success_at=excluded.last_sync_success_at
                """, arguments: [cursor, acquiredAt.rawValue, acquiredAt.rawValue])
        }
    }

    public func recordSyncAttempt(at: Instant, success: Bool) throws {
        let binding = binding
        try database.write { db in
            try Self.requireBinding(db, binding: binding)
            _ = try Self.loadSyncMetadata(db)
            try db.execute(sql: """
                INSERT INTO next_sync_state(singleton, last_sync_attempt_at, last_sync_success_at)
                VALUES (1, ?, ?)
                ON CONFLICT(singleton) DO UPDATE SET last_sync_attempt_at=excluded.last_sync_attempt_at,
                    last_sync_success_at=COALESCE(excluded.last_sync_success_at, next_sync_state.last_sync_success_at)
                """, arguments: [at.rawValue, success ? at.rawValue : nil])
        }
    }

    public func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.acknowledgeReceipt(entryId: entryId, receipt: receipt, confirmedRecord: confirmedRecord)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    public func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    public func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let item = try state.createSession(taskId: taskId, timing: timing, sessionId: sessionId, entryId: entryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db)
            return item
        }
    }

    public func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let item = try state.updateSession(sessionId: sessionId, timing: timing, entryId: entryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db)
            return item
        }
    }

    public func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let item = try state.deleteSession(sessionId: sessionId, entryId: entryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db)
            return item
        }
    }

    public func completeRecurringTask(
        taskId: DomainID,
        completedAt: Instant,
        nextTaskId: DomainID,
        ruleParameters: RecurrenceRuleParameters?,
        completeEntryId: DomainID,
        createEntryId: DomainID,
        createdAt: Instant
    ) throws -> RecurrenceNextResult {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.completeRecurringTask(
                taskId: taskId,
                completedAt: completedAt,
                nextTaskId: nextTaskId,
                ruleParameters: ruleParameters,
                completeEntryId: completeEntryId,
                createEntryId: createEntryId,
                createdAt: createdAt
            )
            try Self.save(state, replacing: previous, db: db)
            return result
        }
    }

    public func fetchProposals(status: ProposalStatus?) throws -> [ProposalRecord] {
        let binding = binding
        return try database.read { db in
            try Self.load(db, binding: binding).fetchProposals(status: status)
        }
    }

    public func queueProposalDecision(reviewed: ProposalRecord, decision: ProposalDecisionType, mutationId: DomainID) throws {
        let binding = binding
        try database.write { db in
            let state = try Self.load(db, binding: binding)
            guard reviewed.workspaceId == binding.workspaceId, reviewed.status == .pending,
                  reviewed.revision > 0, reviewed.revision < 9_007_199_254_740_991,
                  reviewed.reviewedEffects?.isEmpty == false,
                  state.proposals[reviewed.id.rawValue] == reviewed else { throw RepositoryError.revisionConflict }
            let request = ProposalDecisionRequest(mutationId: mutationId, expectedRevision: reviewed.revision,
                planId: reviewed.planId, payloadSha256: reviewed.payloadSha256, decision: decision)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try db.execute(sql: """
                INSERT INTO next_proposal_decision(proposal_id, mutation_id, decision, request_bytes)
                VALUES (?, ?, ?, ?)
                """, arguments: [reviewed.id.rawValue, mutationId.rawValue, decision.rawValue, try encoder.encode(request)])
        }
    }

    func queuedDecisions() throws -> [PendingProposalDecision] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT proposal_id, request_bytes FROM next_proposal_decision WHERE refusal IS NULL ORDER BY rowid")
                .map { PendingProposalDecision(proposalId: try DomainID($0["proposal_id"] as String), requestBytes: $0["request_bytes"]) }
        }
    }

    func refuseDecision(_ pending: PendingProposalDecision, reason: String) throws {
        try database.write { db in
            try db.execute(sql: "UPDATE next_proposal_decision SET refusal=? WHERE proposal_id=? AND request_bytes=?",
                           arguments: [reason, pending.proposalId.rawValue, pending.requestBytes])
        }
    }

    public func discardRefusedDecision(_ id: DomainID) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM next_proposal_decision WHERE proposal_id=? AND refusal IS NOT NULL", arguments: [id.rawValue])
            guard db.changesCount == 1 else { throw RepositoryError.invalidTransition }
        }
    }

    func confirmDecision(_ pending: PendingProposalDecision, reply: ProposalDecisionReply) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let command = try JSONDecoder().decode(ProposalDecisionRequest.self, from: pending.requestBytes)
            let result = reply.record, receipt = reply.receipt
            let maximumRevision: Int64 = 9_007_199_254_740_991
            guard command.expectedRevision > 0, command.expectedRevision < maximumRevision,
                  let reviewed = state.proposals[pending.proposalId.rawValue], let effects = reviewed.reviewedEffects,
                  result.id == reviewed.id, result.workspaceId == binding.workspaceId, result.planId == command.planId,
                  result.payloadSha256 == command.payloadSha256, result.targetEntityIds == reviewed.targetEntityIds,
                  result.status == (command.decision == .accept ? .accepted : .rejected),
                  receipt.entityId == result.id, receipt.workspaceId == binding.workspaceId, receipt.action == "decide_proposal",
                  receipt.mutationId == command.mutationId, receipt.beforeRevision == command.expectedRevision,
                  receipt.afterRevision == command.expectedRevision + 1, result.revision == receipt.afterRevision,
                  reply.effects.count == (command.decision == .accept ? effects.count : 0) else { throw RepositoryError.payloadMismatch }
            for (effect, committed) in zip(effects, reply.effects) {
                guard committed.beforeRevision >= 0, committed.beforeRevision < maximumRevision,
                      committed.workspaceId == binding.workspaceId, effect["action"] == .string(committed.action),
                      effect["entityId"] == .string(committed.entityId.rawValue),
                      effect["expectedRevision"] == .integer(committed.beforeRevision),
                      committed.afterRevision == committed.beforeRevision + 1 else { throw RepositoryError.payloadMismatch }
            }
            try db.execute(sql: "DELETE FROM next_proposal_decision WHERE proposal_id=? AND request_bytes=?",
                           arguments: [result.id.rawValue, pending.requestBytes])
            guard db.changesCount == 1 else { throw RepositoryError.entryNotFound }
            state.recordProposal(result.record(preserving: reviewed))
            try Self.save(state, replacing: previous, db: db)
        }
    }

    func cacheOwnerReviews(_ reviews: [ProposalRecord]) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let queued = Set(state.pendingProposalDecisions.keys)
            state.proposals = state.proposals.filter { queued.contains($0.value.id) }
            for review in reviews {
                guard review.workspaceId == binding.workspaceId else { throw RepositoryError.bindingMismatch }
                if !queued.contains(review.id) { state.recordProposal(review) }
            }
            try Self.save(state, replacing: previous, db: db)
        }
    }

    public func recordProposal(_ proposal: ProposalRecord) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            state.recordProposal(proposal)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    public func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) throws -> MutationReceipt {
        guard !serverAuthoritative else {
            throw RepositoryError.unsupportedOperation("Account decisions require server confirmation.")
        }
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let receipt = try state.decideProposal(id: id, decision: decision, mutationId: mutationId)
            try Self.save(state, replacing: previous, db: db)
            return receipt
        }
    }

    public func fetchConnectionSummaries() throws -> [ConnectionSummary] {
        let binding = binding
        return try database.read { db in
            try Self.load(db, binding: binding).fetchConnectionSummaries()
        }
    }

    public func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            state.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
            try Self.save(state, replacing: previous, db: db)
        }
    }

    @discardableResult
    public func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        guard !serverAuthoritative else {
            throw RepositoryError.unsupportedOperation("Account decisions require server confirmation.")
        }
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let item = try state.resolveDeadlineConflict(taskId: taskId, chosenDeadline: chosenDeadline, expectedRevision: expectedRevision, mutationId: mutationId, entryId: entryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db)
            return item
        }
    }

    public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.stageGuarded(request, entryId: entryId, createdAt: createdAt, guarding: guardValue); try Self.save(state, replacing: previous, db: db); return result
        }
    }
    public func preview(_ action: TaskUIAction) throws -> TaskUIActionPreview {
        let binding = binding
        return try database.read { db in try Self.load(db, binding: binding).previewAction(action) }
    }
    public func commit(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) throws -> TaskUIActionJournal {
        try commitAction(preview, operationId: operationId)
    }
    // Failure seam runs after every journal/index write, inside the same transaction.
    func commitAction(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID,
                      afterSave: (@Sendable (Database) throws -> Void)? = nil) throws -> TaskUIActionJournal {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.commitAction(preview, operationId: operationId)
            try Self.save(state, replacing: previous, db: db); try afterSave?(db); return result
        }
    }
    public func inspect(_ operationId: LocalTaskOperationID?) throws -> [TaskUIActionJournal] {
        let binding = binding
        return try database.read { db in
            try Self.load(db, binding: binding).uiActions.values.filter { operationId == nil || $0.group.operationId == operationId }
                .sorted { $0.group.operationId < $1.group.operationId }
        }
    }
    public func cancel(_ operationId: LocalTaskOperationID) throws -> TaskUIActionJournal {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.cancelAction(operationId)
            try Self.save(state, replacing: previous, db: db); return result
        }
    }

    public func close() throws { try database.close() }

    private static func requireBinding(_ db: Database, binding: WorkspaceBinding) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT subject, workspace_id FROM next_binding WHERE singleton=1"),
              UUID(uuidString: row["subject"]) == binding.subject,
              row["workspace_id"] as String == binding.workspaceId.rawValue else { throw RepositoryError.bindingMismatch }
    }

    private static func load(_ db: Database, binding: WorkspaceBinding) throws -> RepositoryState {
        try requireBinding(db, binding: binding)
        var state = RepositoryState(binding: binding)
        let decoder = JSONDecoder()
        for row in try Row.fetchAll(db, sql: "SELECT id, kind FROM next_identity") {
            let id: String = row["id"], kind: String = row["kind"]
            guard let type = EntityKind(rawValue: kind) else { throw RepositoryError.invalidValue("identity registry") }
            _ = try DomainID(id); state.identities[id] = type
        }
        for row in try Row.fetchAll(db, sql: "SELECT id, kind, local_version, payload FROM next_entity") {
            let entity = try decoder.decode(CachedEntity.self, from: row["payload"])
            let id: String = row["id"], kind: String = row["kind"], version: Int64 = row["local_version"]
            guard entity.id.rawValue == id, entity.kind.rawValue == kind, entity.localVersion == version,
                  entity.workspaceId == binding.workspaceId, entity.confirmed != nil || entity.draft != nil,
                  version > 0, version < Int64.max, state.identities[id] == entity.kind,
                  entity.confirmed == nil || (entity.confirmed!.metadata.id == entity.id && entity.confirmed!.metadata.workspaceId == binding.workspaceId && entity.confirmed!.kind == entity.kind),
                  entity.draft == nil || entity.draft!.kind == entity.kind else { throw RepositoryError.invalidValue("cached entity") }
            state.entities[id] = entity
        }
        for row in try Row.fetchAll(db, sql: "SELECT entry_id, mutation_id, ordinal, state, attempts, payload FROM next_outbox ORDER BY ordinal") {
            let stored = try decoder.decode(StoredOutbox.self, from: row["payload"])
            let id: String = row["entry_id"], mutation: String = row["mutation_id"], ordinal: Int64 = row["ordinal"]
            let status: String = row["state"], attempts: Int64 = row["attempts"]
            guard stored.item.clientEntryId.rawValue == id, stored.item.request.mutationId.rawValue == mutation,
                  stored.order == ordinal, ordinal >= 0, ordinal < Int64.max,
                  stored.item.state.rawValue == status, stored.item.attempts == attempts, attempts >= 0,
                  stored.item.request.workspaceId == binding.workspaceId,
                  try decoder.decode(MutationRequest.self, from: stored.item.requestBytes) == stored.item.request else { throw RepositoryError.invalidValue("outbox row") }
            let associations = try String.fetchAll(db,
                sql: "SELECT entity_id FROM next_outbox_affected WHERE entry_id = ?", arguments: [id])
            guard Set(associations) == stored.affectedIds,
                  stored.affectedIds.contains(stored.item.request.entityId.rawValue) else {
                throw RepositoryError.invalidValue("outbox associations")
            }
            state.outbox[id] = stored; state.nextOrder = max(state.nextOrder, ordinal + 1)
        }
        for row in try Row.fetchAll(db, sql: "SELECT * FROM next_import_session") {
            var journal = try decoder.decode(LegacyImportJournal.self, from: row["archive"])
            let id: String = row["session_id"], statusText: String = row["status"]
            guard journal.bundle.importSessionId.rawValue == id, journal.bundle.sourceKey == row["source_key"] as String,
                  journal.bundle.sourceContainerId.rawValue == row["source_container_id"] as String,
                  journal.previewSha256 == row["preview_sha256"] as String, journal.nextBatch == 0, journal.status == .prepared,
                  journal.bundle.workspaceId == binding.workspaceId, let status = LegacyImportStatus(rawValue: statusText) else {
                throw LegacyImportError.invalidBundle("stored journal")
            }
            journal.nextBatch = row["next_batch"]; journal.status = status; try journal.validate()
            let artifacts = try Row.fetchAll(db, sql: "SELECT * FROM next_import_artifact WHERE session_id = ?", arguments: [id])
            let records = try Row.fetchAll(db, sql: "SELECT * FROM next_import_record WHERE session_id = ?", arguments: [id])
            let batches = try Row.fetchAll(db, sql: "SELECT * FROM next_import_batch WHERE session_id = ? ORDER BY ordinal", arguments: [id])
            guard artifacts.count == journal.bundle.artifacts.count, records.count == journal.bundle.sourceEvidence.count,
                  batches.count == journal.batches.count else { throw LegacyImportError.invalidBundle("stored archive counts") }
            for artifact in journal.bundle.artifacts {
                guard let stored = artifacts.first(where: { $0["artifact_id"] as String == artifact.id.rawValue }),
                      stored["relative_path"] as String == artifact.relativePath, stored["sha256"] as String == artifact.sha256,
                      try decoder.decode(ImportArtifact.self, from: stored["payload"]) == artifact else { throw LegacyImportError.invalidBundle("stored artifact") }
            }
            for evidence in journal.bundle.sourceEvidence {
                guard let stored = records.first(where: { $0["source_record_id"] as String == evidence.sourceRecordId.rawValue }),
                      stored["entity_id"] as String == evidence.entityId.rawValue,
                      try decoder.decode(ImportRecordEvidence.self, from: stored["evidence"]) == evidence else { throw LegacyImportError.invalidBundle("stored mapping") }
            }
            for (index, batch) in journal.batches.enumerated() {
                guard batches[index]["ordinal"] as Int == index, batches[index]["mutation_id"] as String == batch.request.mutationId.rawValue,
                      batches[index]["request_bytes"] as Data == batch.requestBytes else { throw LegacyImportError.invalidBundle("stored payload") }
            }
            state.imports[id] = journal
        }
        for row in try Row.fetchAll(db, sql: "SELECT * FROM next_import_provenance") {
            let id: String = row["entity_id"], session: String = row["session_id"]
            let provenance = try decoder.decode(LocalImportProvenance.self, from: row["payload"])
            guard let journal = state.imports[session], provenance.importSessionId.rawValue == session,
                  provenance.sourceRecordId.rawValue == row["source_record_id"] as String,
                  journal.bundle.sourceEvidence.contains(where: { $0.entityId.rawValue == id && $0.sourceRecordId == provenance.sourceRecordId }),
                  state.identities[id] != nil else { throw LegacyImportError.invalidBundle("stored provenance") }
            if let entity = state.entities[id], entity.importProvenance != provenance { throw LegacyImportError.invalidBundle("entity provenance") }
        }
        for entity in state.entities.values where entity.importProvenance != nil {
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_import_provenance WHERE entity_id = ?", arguments: [entity.id.rawValue]) == 1 else {
                throw LegacyImportError.invalidBundle("missing provenance")
            }
        }
        for row in try Row.fetchAll(db, sql: "SELECT * FROM next_ui_action ORDER BY operation_id") {
            let id: String = row["operation_id"], bytes: Data = row["payload"], hash: String = row["confirmation_sha256"]
            let preview = try decoder.decode(TaskUIActionPreview.self, from: bytes)
            guard let status = TaskUIActionStatus(rawValue: row["status"]), preview.binding == binding,
                  ImportEncoding.sha256(bytes) == hash, try ImportEncoding.canonical(preview) == bytes,
                  preview.effects.count <= 100, !preview.effects.isEmpty,
                  preview.guards.map(\.entityId) == preview.guards.map(\.entityId).sorted(),
                  preview.affectedIds == preview.effects.map(\.entityId),
                  Set(preview.affectedIds).count == preview.effects.count else { throw RepositoryError.invalidValue("local action payload") }
            let affected = try String.fetchAll(db, sql: "SELECT entity_id FROM next_ui_action_affected WHERE operation_id = ? ORDER BY entity_id", arguments: [id])
            let scopes = try String.fetchAll(db, sql: "SELECT scope_key FROM next_ui_action_scope WHERE operation_id = ? ORDER BY scope_key", arguments: [id])
            guard affected == preview.guards.map { $0.entityId.rawValue }, scopes == preview.memberships.map { $0.scope.storageKey }.sorted() else {
                throw RepositoryError.invalidValue("local action associations")
            }
            for effect in preview.effects {
                if let patch = effect.patch {
                    _ = try TaskPatch(patch.fields, structural: true)
                    if let entity = state.entities[effect.entityId.rawValue], case let .task(task) = entity.visibleContent {
                        _ = try TaskContent(json: task.json.merging(patch.fields) { _, new in new })
                    }
                }
            }
            let group = LocalTaskActionGroup(operationId: LocalTaskOperationID(try DomainID(id)), preview: preview, payloadBytes: bytes, localConfirmationHash: hash)
            state.uiActions[id] = TaskUIActionJournal(group: group, status: status)
        }
        let syncMetadata = try loadSyncMetadata(db)
        state.syncCoverage = syncMetadata.coverage
        state.syncState = syncMetadata.state
        for row in try Row.fetchAll(db, sql: "SELECT proposal_id, decision, refusal FROM next_proposal_decision") {
            let raw: String = row["decision"]
            guard let decision = ProposalDecisionType(rawValue: raw) else { throw RepositoryError.invalidValue("proposal decision") }
            let id = try DomainID(row["proposal_id"] as String)
            state.pendingProposalDecisions[id] = decision
            state.refusedProposalDecisions[id] = row["refusal"] as String?
        }
        for row in try Row.fetchAll(db, sql: "SELECT proposal_id, payload FROM next_proposal") {
            let proposal = try decoder.decode(ProposalRecord.self, from: row["payload"])
            let id: String = row["proposal_id"]
            state.proposals[id] = proposal
        }
        for row in try Row.fetchAll(db, sql: "SELECT connection_id, auto_add FROM next_connection_preference") {
            let id: String = row["connection_id"]
            let autoAdd: Int = row["auto_add"]
            state.connectionPreferences[id] = (autoAdd != 0)
        }
        try state.validateReferences()
        return state
    }

    private static func loadSyncMetadata(_ db: Database) throws -> (state: SyncCursorState, coverage: Set<EntityKind>) {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT cursor, cursor_acquired_at, last_sync_attempt_at, last_sync_success_at, entity_types
            FROM next_sync_state WHERE singleton=1
            """) else {
            return (SyncCursorState(), [.task])
        }
        let coverage = try JSONDecoder().decode(Set<EntityKind>.self, from: Data((row["entity_types"] as String).utf8))
        let acquired: String? = row["cursor_acquired_at"]
        let attempt: String? = row["last_sync_attempt_at"]
        let success: String? = row["last_sync_success_at"]
        return (SyncCursorState(cursor: row["cursor"],
                                cursorAcquiredAt: try acquired.map(Instant.init),
                                lastAttemptedAt: try attempt.map(Instant.init),
                                lastSuccessfulAt: try success.map(Instant.init)), coverage)
    }

    private static func saveAssociations(_ row: StoredOutbox, db: Database) throws {
        for id in row.affectedIds.sorted() {
            try db.execute(sql: "INSERT INTO next_outbox_affected(entry_id, entity_id) VALUES(?, ?)",
                           arguments: [row.item.clientEntryId.rawValue, id])
        }
    }

    private static func save(_ state: RepositoryState, replacing previous: RepositoryState, db: Database) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Load/reduce/save all happen inside one SQLite write transaction, including between store instances.
        for (id, kind) in state.identities where previous.identities[id] == nil {
            try db.execute(sql: "INSERT OR IGNORE INTO next_identity(id, kind) VALUES(?, ?)", arguments: [id, kind.rawValue])
        }
        // Preserve unchanged historical payload BLOBs byte-for-byte, including frozen outbox rows.
        for id in previous.outbox.keys where state.outbox[id] == nil {
            try db.execute(sql: "DELETE FROM next_outbox WHERE entry_id = ?", arguments: [id])
        }
        for id in previous.entities.keys where state.entities[id] == nil {
            try db.execute(sql: "DELETE FROM next_entity WHERE id = ?", arguments: [id])
        }
        for (id, entity) in state.entities where previous.entities[id] != entity {
            try db.execute(sql: "INSERT INTO next_entity(id, kind, local_version, payload) VALUES(?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, local_version=excluded.local_version, payload=excluded.payload",
                           arguments: [entity.id.rawValue, entity.kind.rawValue, entity.localVersion, try encoder.encode(entity)])
        }
        let changedOutbox = state.outbox.values.filter { previous.outbox[$0.item.clientEntryId.rawValue] != $0 }
        for row in changedOutbox.sorted(by: { $0.order < $1.order }) {
            let id = row.item.clientEntryId.rawValue
            try db.execute(sql: "DELETE FROM next_outbox WHERE entry_id = ?", arguments: [id])
            try db.execute(sql: "INSERT INTO next_outbox(entry_id, mutation_id, ordinal, state, attempts, payload) VALUES(?, ?, ?, ?, ?, ?)",
                arguments: [id, row.item.request.mutationId.rawValue, row.order, row.item.state.rawValue, row.item.attempts, try encoder.encode(row)])
            try saveAssociations(row, db: db)
        }
        try saveImports(state, db: db)
        for journal in state.uiActions.values {
            let group = journal.group, id = group.operationId.value.rawValue
            if let existing = try Data.fetchOne(db, sql: "SELECT payload FROM next_ui_action WHERE operation_id = ?", arguments: [id]) {
                guard existing == group.payloadBytes else { throw RepositoryError.payloadMismatch }
                try db.execute(sql: "UPDATE next_ui_action SET status = ? WHERE operation_id = ?", arguments: [journal.status.rawValue, id])
            } else {
                try db.execute(sql: "INSERT INTO next_ui_action VALUES(?, ?, ?, ?)", arguments: [id, journal.status.rawValue, group.localConfirmationHash, group.payloadBytes])
                for capture in group.preview.guards {
                    try db.execute(sql: "INSERT INTO next_ui_action_affected VALUES(?, ?)", arguments: [id, capture.entityId.rawValue])
                }
                for membership in group.preview.memberships {
                    try db.execute(sql: "INSERT INTO next_ui_action_scope VALUES(?, ?)", arguments: [id, membership.scope.storageKey])
                }
            }
        }
        try db.execute(sql: """
            INSERT INTO next_sync_state(singleton, cursor, cursor_acquired_at, snapshot_lease_token, last_sync_attempt_at, last_sync_success_at)
            VALUES(1, ?, ?, NULL, ?, ?)
            ON CONFLICT(singleton) DO UPDATE SET
                cursor=excluded.cursor,
                cursor_acquired_at=excluded.cursor_acquired_at,
                last_sync_attempt_at=excluded.last_sync_attempt_at,
                last_sync_success_at=excluded.last_sync_success_at
            """,
            arguments: [
                state.syncState.cursor,
                state.syncState.cursorAcquiredAt?.rawValue,
                state.syncState.lastAttemptedAt?.rawValue,
                state.syncState.lastSuccessfulAt?.rawValue
            ]
        )
        try db.execute(sql: "UPDATE next_sync_state SET entity_types=? WHERE singleton=1",
            arguments: [String(decoding: try JSONEncoder().encode(state.syncCoverage.map(\.rawValue).sorted()), as: UTF8.self)])
        for row in try Row.fetchAll(db, sql: "SELECT proposal_id FROM next_proposal") {
            let id: String = row["proposal_id"]
            if state.proposals[id] == nil {
                try db.execute(sql: "DELETE FROM next_proposal WHERE proposal_id = ?", arguments: [id])
            }
        }
        for (id, proposal) in state.proposals {
            let bytes = try encoder.encode(proposal)
            try db.execute(sql: """
                INSERT INTO next_proposal(proposal_id, workspace_id, revision, plan_id, payload_sha256, status, source_connection_id, source_title, created_at, decision_at, approved_by_user_id, payload)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(proposal_id) DO UPDATE SET
                    revision=excluded.revision, status=excluded.status, decision_at=excluded.decision_at, approved_by_user_id=excluded.approved_by_user_id, payload=excluded.payload
            """, arguments: [
                id, proposal.workspaceId.rawValue, proposal.revision, proposal.planId.rawValue, proposal.payloadSha256,
                proposal.status.rawValue, proposal.sourceConnectionId?.rawValue, proposal.sourceTitle,
                proposal.createdAt.rawValue, proposal.decisionAt?.rawValue, proposal.approvedByUserId, bytes
            ])
        }
        for (id, autoAdd) in state.connectionPreferences {
            try db.execute(sql: """
                INSERT INTO next_connection_preference(connection_id, auto_add)
                VALUES(?, ?)
                ON CONFLICT(connection_id) DO UPDATE SET auto_add=excluded.auto_add
            """, arguments: [id, autoAdd ? 1 : 0])
        }
    }

    private static func saveImports(_ state: RepositoryState, db: Database) throws {
        for journal in state.imports.values {
            let id = journal.bundle.importSessionId.rawValue
            if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_import_session WHERE session_id = ?", arguments: [id]) == 0 {
                var archive = journal; archive.nextBatch = 0; archive.status = .prepared
                try db.execute(sql: "INSERT INTO next_import_session VALUES(?, ?, ?, ?, ?, ?, ?)",
                    arguments: [id, journal.bundle.sourceKey, journal.bundle.sourceContainerId.rawValue, journal.previewSha256,
                                try ImportEncoding.canonical(archive), journal.nextBatch, journal.status.rawValue])
                for artifact in journal.bundle.artifacts {
                    try db.execute(sql: "INSERT INTO next_import_artifact VALUES(?, ?, ?, ?, ?)", arguments:
                        [artifact.id.rawValue, id, artifact.relativePath, artifact.sha256, try ImportEncoding.canonical(artifact)])
                }
                for evidence in journal.bundle.sourceEvidence {
                    try db.execute(sql: "INSERT INTO next_import_record VALUES(?, ?, ?, ?)", arguments:
                        [evidence.sourceRecordId.rawValue, id, evidence.entityId.rawValue, try ImportEncoding.canonical(evidence)])
                }
                for batch in journal.batches {
                    try db.execute(sql: "INSERT INTO next_import_batch VALUES(?, ?, ?, ?)", arguments:
                        [id, batch.ordinal, batch.request.mutationId.rawValue, batch.requestBytes])
                }
            } else {
                try db.execute(sql: "UPDATE next_import_session SET next_batch = ?, status = ? WHERE session_id = ?",
                    arguments: [journal.nextBatch, journal.status.rawValue, id])
            }
        }
        for entity in state.entities.values {
            if let provenance = entity.importProvenance {
                try db.execute(sql: "INSERT OR IGNORE INTO next_import_provenance VALUES(?, ?, ?, ?)", arguments:
                    [entity.id.rawValue, provenance.importSessionId.rawValue, provenance.sourceRecordId.rawValue, try ImportEncoding.canonical(provenance)])
            }
        }
    }

    public func prepareImport(_ bundle: LegacyImportBundle) throws -> LegacyImportJournal {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.prepareImport(bundle)
            try Self.save(state, replacing: previous, db: db); return result
        }
    }
    public func inspectImport(_ sessionId: DomainID?) throws -> [LegacyImportJournal] {
        let binding = binding
        return try database.read { db in
            try Self.load(db, binding: binding).imports.values.filter { sessionId == nil || $0.bundle.importSessionId == sessionId }
                .sorted { $0.bundle.importSessionId < $1.bundle.importSessionId }
        }
    }
    public func applyNextImportBatch(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?) throws -> LegacyImportJournal {
        try applyImport(sessionId, approvedPreviewSha256: approvedPreviewSha256, observedManifestSha256: observedManifestSha256)
    }
    // Transaction seam exercises crash/failure before commit without exposing it to the app.
    func applyImport(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?,
                     resuming: Bool = false, afterSave: (@Sendable (Database) throws -> Void)? = nil) throws -> LegacyImportJournal {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.applyImport(sessionId, approvedHash: approvedPreviewSha256, observedManifest: observedManifestSha256, resuming: resuming)
            try Self.save(state, replacing: previous, db: db); try afterSave?(db); return result
        }
    }
    public func resumeImport(_ sessionId: DomainID, approvedPreviewSha256: String) throws -> LegacyImportJournal {
        try applyImport(sessionId, approvedPreviewSha256: approvedPreviewSha256, observedManifestSha256: nil, resuming: true)
    }
    public func rollbackImport(_ sessionId: DomainID) throws -> LegacyImportJournal {
        let binding = binding
        return try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            let result = try state.rollbackImport(sessionId)
            try Self.save(state, replacing: previous, db: db); return result
        }
    }
}

extension SQLiteRepository: TaskSessionCaptureRepository {
    public func captureTask(_ task: MutationRequest, taskEntryId: DomainID, session: MutationRequest,
                            sessionEntryId: DomainID, createdAt: Instant) throws {
        let binding = binding
        try database.write { db in
            let previous = try Self.load(db, binding: binding)
            var state = previous
            try state.captureTask(task, taskEntryId: taskEntryId, session: session, sessionEntryId: sessionEntryId, createdAt: createdAt)
            try Self.save(state, replacing: previous, db: db)
        }
    }
}
