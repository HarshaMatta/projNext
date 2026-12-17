import Foundation
import Testing
import GRDB
import NextDomain
@testable import NextStorage

private func domainID(_ value: String) throws -> DomainID { try DomainID(value) }
private let domainTime = try! Instant("2027-01-15T10:00:00.000Z")
private let domainBinding = WorkspaceBinding(subject: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, workspaceId: try! DomainID("domain-workspace"))
private func domainMeta(_ id: String, _ revision: Int64 = 1) throws -> RecordMetadata {
    RecordMetadata(id: try domainID(id), workspaceId: domainBinding.workspaceId, revision: revision, createdAt: domainTime, updatedAt: domainTime)
}
private func domainTask(_ revision: Int64 = 1, title: String = "Canonical task") throws -> DomainRecord {
    .task(TaskRecord(metadata: try domainMeta("domain-task", revision), content: TaskContent(title: title)))
}
private func domainProject() throws -> DomainRecord {
    .project(ProjectRecord(metadata: try domainMeta("domain-project"), content: ProjectContent(title: "Canonical project")))
}
private func domainSession() throws -> DomainRecord {
    .session(WorkSessionRecord(metadata: try domainMeta("domain-session"), content: SessionContent(taskId: try domainID("domain-task"),
        timing: .resolved(startAt: domainTime, endAt: try Instant("2027-01-15T10:30:00.000Z"), timeZoneId: "America/New_York"))))
}

@Test func mixedSnapshotCoveragePersistsAndTaskOnlyResetKeepsOtherDomains() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let repo = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    let project = try domainProject(), task = try domainTask(), session = try domainSession()
    try await repo.resetCoveredSnapshot(records: [session, task, project], coverage: [.task,.project,.workSession], resumeCursor: "mixed", acquiredAt: domainTime)
    #expect(try await repo.snapshot().syncCoverage == [.task,.project,.workSession])
    let reopened = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    #expect(try await reopened.snapshot().syncCoverage == [.task,.project,.workSession])
    try await reopened.resetCoveredSnapshot(records: [task], coverage: [.task], resumeCursor: "task-only", acquiredAt: domainTime)
    #expect(try await reopened.snapshot().entity(project.metadata.id)?.confirmed == project)
    #expect(try await reopened.snapshot().entity(session.metadata.id)?.confirmed == session)
    #expect(try await reopened.snapshot().syncCoverage == [.task])
}

@Test func databaseFailureCannotCommitAChangeWithoutItsCursor() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let repo = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    try await repo.cacheConfirmed([domainTask()])
    try await repo.saveSyncCursor("before", acquiredAt: domainTime)
    let before = try await repo.snapshot()
    let db = try DatabaseQueue(path: url.path)
    try await db.write { db in
        try db.execute(sql: "CREATE TRIGGER reject_cursor BEFORE UPDATE ON next_sync_state BEGIN SELECT RAISE(ABORT,'synthetic cursor failure'); END")
    }
    await #expect(throws: (any Error).self) {
        try await repo.applyChangesPage(records: [domainTask(2, title: "Must roll back")], cursor: "after", acquiredAt: domainTime)
    }
    #expect(try await repo.snapshot() == before)
    #expect(try await repo.fetchSyncState().cursor == "before")
}

@Test func relatedSessionAcknowledgmentIsAtomicAndDoesNotInventServerMetadata() async throws {
    let repo = InMemoryRepository(binding: domainBinding)
    try await repo.cacheConfirmed([domainTask()])
    let session = try domainSession(), mutation = try domainID("create-domain-session")
    let timing = SessionTiming.resolved(startAt: domainTime, endAt: try Instant("2027-01-15T10:30:00.000Z"), timeZoneId: "America/New_York")
    let item = try await repo.createSession(taskId: domainID("domain-task"), timing: timing, sessionId: session.metadata.id, entryId: mutation, createdAt: domainTime)
    let receipt = MutationReceipt(receiptId: try domainID("receipt"), mutationId: item.request.mutationId, entityId: session.metadata.id,
        action: .createSession, beforeRevision: 0, afterRevision: 1, sequence: 1)
    let before = await repo.snapshot()
    await #expect(throws: (any Error).self) {
        try await repo.acknowledgeCanonicalReceipt(entryId: item.clientEntryId, receipt: receipt, records: [domainProject()])
    }
    #expect(await repo.snapshot() == before)
    try await repo.acknowledgeCanonicalReceipt(entryId: item.clientEntryId, receipt: receipt, records: [session, domainTask(2)])
    #expect(await repo.snapshot().outbox.isEmpty)
    #expect(await repo.snapshot().entity(session.metadata.id)?.confirmed == session)
    #expect(await repo.snapshot().entity(try domainID("domain-task"))?.confirmedRevision == 2)
}

@Test func mixedSnapshotRejectsDuplicatesAndCoverageMismatchWithoutReplacingCache() async throws {
    let repo = InMemoryRepository(binding: domainBinding)
    let task = try domainTask(); try await repo.cacheConfirmed([task])
    let before = await repo.snapshot()
    await #expect(throws: (any Error).self) {
        try await repo.resetCoveredSnapshot(records: [task,task], coverage: [.task,.project], resumeCursor: "bad", acquiredAt: domainTime)
    }
    #expect(await repo.snapshot() == before)
    let projectWithTaskID = DomainRecord.project(ProjectRecord(metadata: task.metadata, content: ProjectContent(title: "Wrong kind")))
    await #expect(throws: RepositoryError.identityCollision) {
        try await repo.resetCoveredSnapshot(records: [projectWithTaskID], coverage: [.task, .project], resumeCursor: "bad", acquiredAt: domainTime)
    }
    #expect(await repo.snapshot() == before)
    await #expect(throws: (any Error).self) {
        try await repo.resetCoveredSnapshot(records: [domainProject()], coverage: [.task], resumeCursor: "bad", acquiredAt: domainTime)
    }
    #expect(await repo.snapshot() == before)
}

@Test func pendingIndependentSessionsSurviveResetWithoutComparingParentRevision() async throws {
    for sqlite in [false, true] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repo: any TaskRepository = sqlite ? try SQLiteRepository(databaseURL: url, binding: domainBinding) : InMemoryRepository(binding: domainBinding)
        try await repo.cacheConfirmed([domainTask(8)])
        let timing = SessionTiming.resolved(startAt: domainTime, endAt: try Instant("2027-01-15T10:30:00Z"), timeZoneId: "America/New_York")
        for id in ["first", "second"] {
            _ = try await repo.createSession(taskId: domainID("domain-task"), timing: timing, sessionId: domainID(id), entryId: domainID("entry-" + id), createdAt: domainTime)
        }
        let before = try await repo.snapshot().outbox
        try await repo.resetToSnapshot(records: [domainTask(8)], resumeCursor: "new", acquiredAt: domainTime)
        let after = try await repo.snapshot()
        #expect(after.outbox == before)
        #expect(after.outbox.allSatisfy { $0.state == .pending })
        #expect(after.entities.filter { $0.kind == .workSession }.count == 2)
    }
}

@Test func atomicTaskSessionCaptureRollsBackOnInvalidSessionAndPersistsBothRequests() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let repo = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    let task = try MutationRequest(mutationId: domainID("capture-task-mutation"), workspaceId: domainBinding.workspaceId,
        entityId: domainID("capture-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("Captured"), "due": .null])
    func session(_ taskID: String) throws -> MutationRequest {
        try MutationRequest(mutationId: domainID("capture-session-mutation"), workspaceId: domainBinding.workspaceId,
            entityId: domainID("capture-session"), action: "create_session", expectedRevision: 0,
            data: ["taskId": .string(taskID), "timing": .object(["kind": .string("resolved"), "startAt": .string("2027-01-15T10:00:00Z"),
                "endAt": .string("2027-01-15T11:00:00Z"), "timeZoneId": .string("America/New_York")])])
    }
    await #expect(throws: RepositoryError.self) {
        try await repo.captureTask(task, taskEntryId: domainID("capture-task-entry"), session: session("wrong"), sessionEntryId: domainID("capture-session-entry"), createdAt: domainTime)
    }
    #expect(try await repo.snapshot().entities.isEmpty)
    try await repo.captureTask(task, taskEntryId: domainID("capture-task-entry"), session: session("capture-task"), sessionEntryId: domainID("capture-session-entry"), createdAt: domainTime)
    let before = try await repo.snapshot()
    let reopened = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    #expect(try await reopened.snapshot() == before)
    #expect(before.outbox.map { $0.request.action } == [.createTask, .createSession])
    #expect(before.taskProjections.first?.content.due == nil)
}

@Test func projectAndSessionConflictsCanDiscardCanonicalStateOrReapplyWithFreshIdentity() async throws {
    for sqlite in [false, true] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repo: any TaskRepository = sqlite ? try SQLiteRepository(databaseURL: url, binding: domainBinding) : InMemoryRepository(binding: domainBinding)
        let resolver = try #require(repo as? any TaskConflictResolving)
        try await repo.cacheConfirmed([domainProject(), domainTask(), domainSession()])
        let projectEdit = try MutationRequest(mutationId: domainID("project-edit"), workspaceId: domainBinding.workspaceId,
            entityId: domainID("domain-project"), action: "update_project", expectedRevision: 1, data: ["title": .string("Local title")])
        _ = try await repo.stage(projectEdit, entryId: domainID("project-entry"), createdAt: domainTime)
        let sessionEdit = try MutationRequest(mutationId: domainID("session-edit"), workspaceId: domainBinding.workspaceId,
            entityId: domainID("domain-session"), action: "delete_session", expectedRevision: 1)
        _ = try await repo.stage(sessionEdit, entryId: domainID("session-entry"), createdAt: domainTime)
        let remoteProject = DomainRecord.project(ProjectRecord(metadata: try domainMeta("domain-project", 2), content: ProjectContent(title: "Remote title")))
        let remoteSession = DomainRecord.session(WorkSessionRecord(metadata: try domainMeta("domain-session", 2), content: SessionContent(taskId: try domainID("domain-task"),
            timing: .resolved(startAt: domainTime, endAt: try Instant("2027-01-15T11:00:00Z"), timeZoneId: "Asia/Tokyo"))))
        try await repo.cacheConfirmed([remoteProject, remoteSession])
        #expect(try await repo.snapshot().outbox.allSatisfy { $0.state == .conflict })
        await #expect(throws: RepositoryError.self) { try await resolver.resolveConflict(entryId: domainID("session-entry"), reviewedRevision: 1, decision: .discard) }
        try await resolver.resolveConflict(entryId: domainID("session-entry"), reviewedRevision: 2, decision: .discard)
        try await resolver.resolveConflict(entryId: domainID("project-entry"), reviewedRevision: 2,
            decision: .reapply(mutationId: domainID("fresh-project-edit"), entryId: domainID("fresh-project-entry"), createdAt: domainTime))
        let after = try await repo.snapshot()
        #expect(after.entity(try domainID("domain-session"))?.confirmed == remoteSession)
        #expect(after.entity(try domainID("domain-session"))?.draft == nil)
        #expect(after.outbox.count == 1 && after.outbox.first?.request.expectedRevision == 2)
        #expect(after.outbox.first?.request.mutationId != projectEdit.mutationId)
        _ = try await repo.createSession(taskId: domainID("domain-task"), timing: .resolved(startAt: domainTime,
            endAt: Instant("2027-01-15T11:00:00Z"), timeZoneId: "UTC"), sessionId: domainID("after-conflict"), entryId: domainID("after-conflict-entry"), createdAt: domainTime)
    }
}

@Test(arguments: [false, true])
func deletedParentLeavesPendingSessionReviewableAndAdvancesCursor(reset: Bool) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let repo = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    let task = try domainTask()
    try await repo.cacheConfirmed([task])
    let sessionId = try domainID("pending-session")
    let pending = try await repo.createSession(taskId: task.metadata.id,
        timing: .resolved(startAt: domainTime, endAt: Instant("2027-01-15T11:00:00Z"), timeZoneId: "UTC"),
        sessionId: sessionId, entryId: domainID("pending-session-entry"), createdAt: domainTime)

    if reset {
        try await repo.resetCoveredSnapshot(records: [], coverage: [.task, .project, .workSession], resumeCursor: "after-delete", acquiredAt: domainTime)
    } else {
        let tombstone = DomainRecord.task(TaskRecord(metadata: RecordMetadata(id: task.metadata.id, workspaceId: domainBinding.workspaceId,
            revision: 2, createdAt: domainTime, updatedAt: domainTime, deletedAt: domainTime), content: TaskContent(title: "Canonical task")))
        try await repo.applyChangesPage(records: [tombstone], cursor: "after-delete", acquiredAt: domainTime)
    }

    let reopened = try SQLiteRepository(databaseURL: url, binding: domainBinding)
    let snapshot = try await reopened.snapshot()
    let conflict = try #require(snapshot.outbox.first)
    #expect(conflict.hasUnavailableSessionTask)
    #expect(conflict.requestBytes == pending.requestBytes)
    #expect(snapshot.entity(sessionId) == nil)
    #expect(snapshot.scheduleProjection.sessions.isEmpty)
    #expect(try await reopened.fetchSyncState().cursor == "after-delete")
    try await reopened.resolveConflict(entryId: conflict.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(try await reopened.snapshot().outbox.isEmpty)
}

@Test func expiredCursorLeavesDeletedSessionEditReviewable() async throws {
    let repo = InMemoryRepository(binding: domainBinding)
    let task = try domainTask(), session = try domainSession()
    try await repo.cacheConfirmed([task, session])
    let request = try MutationRequest(mutationId: domainID("remove-session-mutation"), workspaceId: domainBinding.workspaceId,
        entityId: session.metadata.id, action: "delete_session", expectedRevision: 1)
    let queued = try await repo.stage(request, entryId: domainID("remove-session-entry"), createdAt: domainTime)
    try await repo.resetCoveredSnapshot(records: [task], coverage: [.task, .project, .workSession], resumeCursor: "after-remove", acquiredAt: domainTime)
    let conflict = try #require(await repo.snapshot().outbox.first)
    #expect(conflict.wasRemovedFromSnapshot)
    #expect(conflict.requestBytes == queued.requestBytes)
    try await repo.resolveConflict(entryId: conflict.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(await repo.snapshot().outbox.isEmpty)
}
