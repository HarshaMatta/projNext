#if DEBUG
import Foundation
import NextDomain
import NextStorage

/// Explicit opt-in boundary fault for synthetic UI verification. This is not a physical
/// SQLite disk-failure experiment and never acknowledges or unlocks the failed operation.
actor SyntheticFailureRepository: ValidatedWriteRepository, TaskUIActionRepository, LegacyImportRepository {
    private let base: SQLiteRepository
    private var shouldFail = true
    init(base: SQLiteRepository) { self.base = base }
    private func interceptWrite() async throws {
        guard shouldFail else { return }; shouldFail = false
        let snapshot = try await base.snapshot()
        let id = try DomainID("ui:task:completion")
        guard let entity = snapshot.entity(id), case let .task(record) = entity.confirmed else { throw RepositoryError.missingReference }
        var json = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(record))
        json["revision"] = .integer(record.metadata.revision + 1); json["title"] = .string("Concurrent synthetic update")
        let changed = try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(json))
        try await base.cacheConfirmed([.task(changed)])
        throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "Synthetic one-shot repository boundary failure"])
    }
    func snapshot() async throws -> RepositorySnapshot { try await base.snapshot() }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant,
               validating check: @escaping @Sendable (RepositorySnapshot) throws -> Void) async throws -> OutboxItem {
        try await interceptWrite()
        return try await base.stage(request, entryId: entryId, createdAt: createdAt, validating: check)
    }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await interceptWrite(); return try await base.stage(request, entryId: entryId, createdAt: createdAt)
    }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) async throws -> OutboxItem {
        try await interceptWrite(); return try await base.stage(request, entryId: entryId, createdAt: createdAt, guarding: guardValue)
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
    func fetchSyncState() async throws -> SyncCursorState { try await base.fetchSyncState() }
    func saveSyncCursor(_ cursor: String, acquiredAt: Instant) async throws { try await base.saveSyncCursor(cursor, acquiredAt: acquiredAt) }
    func recordSyncAttempt(at: Instant, success: Bool) async throws { try await base.recordSyncAttempt(at: at, success: success) }
    func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) async throws {
        try await base.acknowledgeOutboxReceipt(entryId: entryId, receipt: receipt, confirmedRecord: confirmedRecord)
    }
    func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) async throws {
        try await base.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt)
    }
    func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await interceptWrite(); return try await base.createSession(taskId: taskId, timing: timing, sessionId: sessionId, entryId: entryId, createdAt: createdAt)
    }
    func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await interceptWrite(); return try await base.updateSession(sessionId: sessionId, timing: timing, entryId: entryId, createdAt: createdAt)
    }
    func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await interceptWrite(); return try await base.deleteSession(sessionId: sessionId, entryId: entryId, createdAt: createdAt)
    }
    func completeRecurringTask(
        taskId: DomainID,
        completedAt: Instant,
        nextTaskId: DomainID,
        ruleParameters: RecurrenceRuleParameters?,
        completeEntryId: DomainID,
        createEntryId: DomainID,
        createdAt: Instant
    ) async throws -> RecurrenceNextResult {
        try await interceptWrite()
        return try await base.completeRecurringTask(
            taskId: taskId,
            completedAt: completedAt,
            nextTaskId: nextTaskId,
            ruleParameters: ruleParameters,
            completeEntryId: completeEntryId,
            createEntryId: createEntryId,
            createdAt: createdAt
        )
    }
    func preview(_ action: TaskUIAction) async throws -> TaskUIActionPreview { try await base.preview(action) }
    func commit(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal {
        try await interceptWrite(); return try await base.commit(preview, operationId: operationId)
    }
    func inspect(_ operationId: LocalTaskOperationID?) async throws -> [TaskUIActionJournal] { try await base.inspect(operationId) }
    func cancel(_ operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal { try await base.cancel(operationId) }
    func prepareImport(_ bundle: LegacyImportBundle) async throws -> LegacyImportJournal { try await base.prepareImport(bundle) }
    func inspectImport(_ sessionId: DomainID?) async throws -> [LegacyImportJournal] { try await base.inspectImport(sessionId) }
    func applyNextImportBatch(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?) async throws -> LegacyImportJournal { try await base.applyNextImportBatch(sessionId, approvedPreviewSha256: approvedPreviewSha256, observedManifestSha256: observedManifestSha256) }
    func resumeImport(_ sessionId: DomainID, approvedPreviewSha256: String) async throws -> LegacyImportJournal { try await base.resumeImport(sessionId, approvedPreviewSha256: approvedPreviewSha256) }
    func rollbackImport(_ sessionId: DomainID) async throws -> LegacyImportJournal { try await base.rollbackImport(sessionId) }
    func fetchProposals(status: ProposalStatus?) async throws -> [ProposalRecord] {
        try await base.fetchProposals(status: status)
    }
    func recordProposal(_ proposal: ProposalRecord) async throws {
        try await base.recordProposal(proposal)
    }
    func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) async throws -> MutationReceipt {
        try await interceptWrite()
        return try await base.decideProposal(id: id, decision: decision, mutationId: mutationId)
    }
    func fetchConnectionSummaries() async throws -> [ConnectionSummary] {
        try await base.fetchConnectionSummaries()
    }
    func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) async throws {
        try await base.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
    }
    func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await interceptWrite()
        return try await base.resolveDeadlineConflict(taskId: taskId, chosenDeadline: chosenDeadline, expectedRevision: expectedRevision, mutationId: mutationId, entryId: entryId, createdAt: createdAt)
    }
}
#endif
