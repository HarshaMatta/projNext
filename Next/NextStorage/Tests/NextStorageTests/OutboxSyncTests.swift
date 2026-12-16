import Foundation
import Testing
import NextDomain
@testable import NextStorage

private final class MockSyncTransport: SyncTransport, @unchecked Sendable {
    var pushResponses: [DomainID: Result<MutationReceipt, SyncError>] = [:]
    var pushedRequests: [MutationRequest] = []
    var pushedBytes: [Data] = []
    var requestedCoverage: Set<EntityKind>?
    var changesResponses: [String: Result<ChangesPage, SyncError>] = [:]
    var snapshotRequests = 0
    var snapshotResponses: [String?: Result<SnapshotPage, SyncError>] = [:]

    func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> {
        let request = try JSONDecoder().decode(MutationRequest.self, from: requestBytes)
        pushedRequests.append(request)
        pushedBytes.append(requestBytes)
        if let response = pushResponses[request.mutationId] {
            return response
        }
        let metadata = RecordMetadata(id: request.entityId, workspaceId: request.workspaceId,
                                      revision: request.expectedRevision + 1, createdAt: makeInstant(), updatedAt: makeInstant())
        let wire: JSONObject
        if request.action == .createSession, let data = request.data {
            let content = try JSONDecoder().decode(SessionContent.self, from: JSONEncoder().encode(data))
            let canonical = WorkSessionRecord(metadata: metadata, content: content)
            wire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(canonical))
        } else {
            guard case let .string(title)? = request.data?["title"] else { throw SyncError.invalidPayload("Expected a title") }
            if request.action == .createProject {
                let record = ProjectRecord(metadata: metadata, content: ProjectContent(title: title))
                wire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(record))
            } else {
                var project: DomainID?
                if case let .string(id)? = request.data?["projectId"] { project = try DomainID(id) }
                let canonical = TaskRecord(metadata: metadata, content: TaskContent(title: title, projectId: project))
                wire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(canonical))
            }
        }
        let receipt = MutationReceipt(
            receiptId: try! DomainID("receipt-\(request.mutationId.rawValue)"),
            mutationId: request.mutationId,
            entityId: request.entityId,
            action: request.action,
            beforeRevision: request.expectedRevision,
            afterRevision: request.expectedRevision + 1,
            sequence: 1, confirmedRecord: wire
        )
        return .success(receipt)
    }

    func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError> {
        if let response = changesResponses[cursor] {
            return response
        }
        return .success(ChangesPage(changes: [], nextCursor: cursor, hasMore: false))
    }

    func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError> {
        snapshotRequests += 1
        if let response = snapshotResponses[pageToken] {
            return response
        }
        return .success(SnapshotPage(records: [], nextPageToken: nil, resumeCursor: "snapshot-cursor-default"))
    }
}

private func makeId(_ val: String) -> DomainID { try! DomainID(val) }
private func makeInstant(_ val: String = "2026-11-10T12:00:00Z") -> Instant { try! Instant(val) }
private func syncBinding(_ workspace: String = "workspace-sync", subject: UUID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!) -> WorkspaceBinding {
    WorkspaceBinding(subject: subject, workspaceId: makeId(workspace))
}

// MARK: - AC1: Edits survive app termination before upload

@Test func editsSurviveAppTerminationBeforeUpload() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let dbURL = root.appendingPathComponent("sync.sqlite")
    let binding = syncBinding()

    // 1. Stage an offline mutation in first repository instance
    let firstRepo = try SQLiteRepository(databaseURL: dbURL, binding: binding)
    let request = try MutationRequest(
        mutationId: makeId("m-offline-1"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-offline-1"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Offline Task 1")]
    )
    let item = try await firstRepo.stage(request, entryId: makeId("entry-1"), createdAt: makeInstant())
    try await firstRepo.transition(makeId("entry-1"), to: .inFlight, error: nil)

    // Simulate abrupt app termination by closing instance without draining
    try await firstRepo.close()

    // 2. Relaunch app: open new SQLiteRepository on the same file
    let restartedRepo = try SQLiteRepository(databaseURL: dbURL, binding: binding)
    let snapshot = try await restartedRepo.snapshot()

    #expect(snapshot.outbox.count == 1)
    #expect(snapshot.outbox[0].clientEntryId == item.clientEntryId)
    #expect(snapshot.outbox[0].request == request)
    #expect(snapshot.outbox[0].requestBytes == item.requestBytes)
    // inFlight item was safely recovered to pending on restart
    #expect(snapshot.outbox[0].state == .pending)
    #expect(snapshot.outbox[0].attempts == 1)

    // Verify optimistic draft visible in snapshot
    let entity = try #require(snapshot.entity(makeId("task-offline-1")))
    #expect(entity.confirmed == nil)
    if case let .task(content) = entity.visibleContent {
        #expect(content.title == "Offline Task 1")
    } else {
        Issue.record("Expected task content in optimistic draft")
    }

    try await restartedRepo.close()
}

// MARK: - AC2: Offline edits reconcile deterministically

@Test func offlineEditsReconcileDeterministically() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let dbURL = root.appendingPathComponent("sync.sqlite")
    let binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

    // 1. Stage multiple offline mutations in sequence
    let req1 = try MutationRequest(
        mutationId: makeId("m-seq-1"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-seq-1"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("First Offline Task")]
    )
    let req2 = try MutationRequest(
        mutationId: makeId("m-seq-2"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-seq-2"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Second Offline Task")]
    )

    _ = try await repo.stage(req1, entryId: makeId("e-1"), createdAt: makeInstant())
    _ = try await repo.stage(req2, entryId: makeId("e-2"), createdAt: makeInstant())

    let transport = MockSyncTransport()
    let engine = SyncEngine(
        repository: repo,
        transport: transport,
        tokenProvider: { "synthetic-jwt-token" },
        workspaceId: binding.workspaceId
    )

    // Set initial cursor
    try await repo.saveSyncCursor("cursor-0", acquiredAt: makeInstant())

    // Configure transport for change feed pull with next cursor
    transport.changesResponses["cursor-0"] = .success(ChangesPage(
        changes: [],
        nextCursor: "cursor-1",
        hasMore: false
    ))

    // 2. Perform sync cycle: drains outbox and pulls changes
    let status = try await engine.syncCycle()
    #expect(status == .completed(pushedCount: 2, pulledCount: 0))

    // 3. Verify pushed in exact sequential order
    let expectedPushed = [makeId("m-seq-1"), makeId("m-seq-2")]
    #expect(transport.pushedRequests.map(\.mutationId) == expectedPushed)

    // 4. Verify outbox is completely drained
    let afterSnapshot = try await repo.snapshot()
    #expect(afterSnapshot.outbox.isEmpty)

    // 5. Verify sync cursor advanced to cursor-1
    let syncState = try await repo.fetchSyncState()
    #expect(syncState.cursor == "cursor-1")
    #expect(syncState.lastSuccessfulAt != nil)

    try await repo.close()
}

// MARK: - AC3: Account switching leaks no prior account tasks

@Test func accountSwitchingLeaksNoPriorAccountTasks() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let manager = AccountStorageManager(rootDirectory: root)

    let bindingA = syncBinding("workspace-alpha", subject: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!)
    let bindingB = syncBinding("workspace-beta", subject: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!)

    // Account A stages private tasks
    let repoA = try await manager.repository(for: bindingA)
    let reqA = try MutationRequest(
        mutationId: makeId("m-private-a"),
        workspaceId: bindingA.workspaceId,
        entityId: makeId("task-secret-a"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Account A Private Secrets")]
    )
    _ = try await repoA.stage(reqA, entryId: makeId("e-a"), createdAt: makeInstant())
    #expect(try await repoA.snapshot().entities.count == 1)

    // Switch to Account B
    let repoB = try await manager.switchAccount(from: bindingA, to: bindingB)
    let snapshotB = try await repoB.snapshot()

    // Assert Account B has zero tasks, zero outbox, zero cross-pollution
    #expect(snapshotB.entities.isEmpty)
    #expect(snapshotB.outbox.isEmpty)
    #expect(snapshotB.binding == bindingB)

    // Cross-access defense: opening Account A's physical file with Account B's binding throws bindingMismatch
    let fileA = manager.databaseURL(for: bindingA)
    do {
        _ = try SQLiteRepository(databaseURL: fileA, binding: bindingB)
        Issue.record("Expected binding mismatch on cross-account file access")
    } catch let error as RepositoryError {
        #expect(error == .bindingMismatch)
    }

    // Switch back to Account A: Account A's state is preserved intact
    let repoAReturn = try await manager.switchAccount(from: bindingB, to: bindingA)
    let snapshotA = try await repoAReturn.snapshot()
    #expect(snapshotA.entities.count == 1)
    #expect(snapshotA.entity(makeId("task-secret-a")) != nil)
    #expect(snapshotA.outbox.count == 1)

    try await manager.closeAll()
}

// MARK: - AC4: Server failures remain visible with recoverable outbox entries

@Test func serverFailuresRemainVisibleWithRecoverableOutboxEntries() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let dbURL = root.appendingPathComponent("sync.sqlite")
    let binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

    // 1. Test 409 Conflict isolation
    let conflictReq = try MutationRequest(
        mutationId: makeId("m-conflict"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-conflict"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Conflicted Task")]
    )
    _ = try await repo.stage(conflictReq, entryId: makeId("e-conflict"), createdAt: makeInstant())

    let transport = MockSyncTransport()
    transport.pushResponses[makeId("m-conflict")] = .failure(.conflict(
        code: "revision_conflict",
        message: "Server revision is ahead",
        deletedRevision: nil
    ))

    let engine = SyncEngine(
        repository: repo,
        transport: transport,
        tokenProvider: { "token" },
        workspaceId: binding.workspaceId
    )

    try await repo.saveSyncCursor("before-conflict", acquiredAt: makeInstant())
    transport.changesResponses["before-conflict"] = .success(ChangesPage(changes: [], nextCursor: "after-conflict", hasMore: false))
    let result = try await engine.syncCycle()
    #expect(try await repo.fetchSyncState().cursor == "after-conflict")
    #expect(result == .conflictEncountered(entryId: makeId("e-conflict"), code: "revision_conflict", message: "Server revision is ahead"))

    // The outbox item MUST NOT be deleted; it stays marked as .conflict with error payload
    let snapshot = try await repo.snapshot()
    #expect(snapshot.outbox.count == 1)
    let outboxItem = snapshot.outbox[0]
    #expect(outboxItem.state == .conflict)
    #expect(outboxItem.lastError == .object([
        "code": .string("revision_conflict"),
        "message": .string("Server revision is ahead")
    ]))
    // Remains visible with pendingState == .conflict for recovery in UI
    #expect(snapshot.pendingState(for: makeId("task-conflict")) == .conflict)

    // 2. Test 403 Permission Required
    let permReq = try MutationRequest(
        mutationId: makeId("m-perm"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-perm"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Protected Resource")]
    )
    _ = try await repo.stage(permReq, entryId: makeId("e-perm"), createdAt: makeInstant())
    transport.pushResponses[makeId("m-perm")] = .failure(.permissionRequired(
        code: "insufficient_scope",
        message: "User permission required"
    ))

    let permResult = try await engine.drainOutbox()
    // It skips m-conflict (already .conflict) and hits m-perm
    #expect(permResult.blockedReason == .permissionRequired(entryId: makeId("e-perm"), code: "insufficient_scope", message: "User permission required"))

    let permSnapshot = try await repo.snapshot()
    let permItem = try #require(permSnapshot.outbox.first { $0.clientEntryId == makeId("e-perm") })
    #expect(permItem.state == .permissionRequired)

    // 3. Test Network Offline failure: item resets to .pending for retry
    let netReq = try MutationRequest(
        mutationId: makeId("m-net"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-net"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Network Retry Task")]
    )
    _ = try await repo.stage(netReq, entryId: makeId("e-net"), createdAt: makeInstant())
    transport.pushResponses[makeId("m-net")] = .failure(.networkUnavailable("Connection lost"))

    let netResult = try await engine.drainOutbox()
    #expect(netResult.blockedReason == .offline("Connection lost"))

    let netSnapshot = try await repo.snapshot()
    let netItem = try #require(netSnapshot.outbox.first { $0.clientEntryId == makeId("e-net") })
    #expect(netItem.state == .pending) // Restored to pending, ready for retry

    try await repo.close()
}

// MARK: - AC5: 410 Cursor Expiry and Snapshot Recovery

@Test func snapshotRateLimitPausesRecoveryWithoutDroppingTheCursor() async throws {
    let binding = syncBinding()
    let repository = InMemoryRepository(binding: binding)
    try await repository.saveSyncCursor("old", acquiredAt: makeInstant())
    let transport = MockSyncTransport()
    transport.changesResponses["old"] = .failure(.cursorExpired)
    transport.snapshotResponses[nil] = .failure(.rateLimited)
    let engine = SyncEngine(repository: repository, transport: transport,
        tokenProvider: { "fixture" }, workspaceId: binding.workspaceId, clock: { makeInstant() })
    for _ in 0..<2 {
        await #expect(throws: SyncError.rateLimited) { try await engine.pullChanges() }
    }
    let independent = try MutationRequest(mutationId: makeId("cooldown-write"), workspaceId: binding.workspaceId,
        entityId: makeId("cooldown-task"), action: "create_task", expectedRevision: 0,
        data: ["title": .string("Independent capture")])
    try await repository.stage(independent, entryId: makeId("cooldown-entry"), createdAt: makeInstant())
    await #expect(throws: SyncError.rateLimited) { try await engine.syncCycle() }
    #expect(transport.pushedRequests.map(\.mutationId) == [independent.mutationId])
    #expect(await repository.snapshot().outbox.isEmpty)
    #expect(transport.snapshotRequests == 1)
    #expect(await repository.fetchSyncState().cursor == "old")
}

@Test func cursorExpiryTriggersSnapshotFallbackPreservingDrafts() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let dbURL = root.appendingPathComponent("sync.sqlite")
    let binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

    // Stage a local offline edit (draft)
    let localReq = try MutationRequest(
        mutationId: makeId("m-local-draft"),
        workspaceId: binding.workspaceId,
        entityId: makeId("task-local-draft"),
        action: "create_task",
        expectedRevision: 0,
        data: ["title": .string("Uncommitted Local Draft")]
    )
    _ = try await repo.stage(localReq, entryId: makeId("e-draft"), createdAt: makeInstant())

    // Set an old expired cursor
    try await repo.saveSyncCursor("expired-cursor-90d", acquiredAt: makeInstant())

    let transport = MockSyncTransport()
    // Mock changes returning 410 cursor expired
    transport.changesResponses["expired-cursor-90d"] = .failure(.cursorExpired)

    // Mock snapshot returning fresh server records
    let serverMeta = RecordMetadata(
        id: makeId("task-server-1"),
        workspaceId: binding.workspaceId,
        revision: 10,
        createdAt: makeInstant(),
        updatedAt: makeInstant()
    )
    let serverContent = try TaskContent(json: [
        "title": .string("Fresh Server Task from Snapshot"),
        "descriptionMarkdown": .string(""),
        "sortKey": .string("001"),
        "projectId": .null,
        "parentId": .null,
        "status": .string("open"),
        "completedAt": .null,
        "due": .null,
        "priority": .null,
        "estimateSeconds": .null,
        "spentSeconds": .null,
        "tags": .array([]),
        "links": .array([]),
        "recurrence": .null
    ])
    let serverRecord = DomainRecord.task(TaskRecord(metadata: serverMeta, content: serverContent))

    func metadata(_ id: String) -> RecordMetadata {
        RecordMetadata(id: makeId(id), workspaceId: binding.workspaceId, revision: 1,
                       createdAt: makeInstant(), updatedAt: makeInstant())
    }
    let project = DomainRecord.project(ProjectRecord(metadata: metadata("saved-project"), content: ProjectContent(title: "Project")))
    let session = DomainRecord.session(WorkSessionRecord(metadata: metadata("saved-session"), content: SessionContent(
        taskId: serverMeta.id, timing: .resolved(startAt: makeInstant(), endAt: makeInstant("2026-11-10T13:00:00Z"), timeZoneId: "UTC"))))
    let revoked = DomainRecord.task(TaskRecord(metadata: metadata("revoked-task"), content: serverContent))
    try await repo.cacheConfirmed([serverRecord, project, session, revoked])
    let lostEdit = try MutationRequest(mutationId: makeId("revoked-edit"), workspaceId: binding.workspaceId,
                                      entityId: revoked.metadata.id, action: "update_task",
                                      expectedRevision: 1, data: ["title": .string("Retained request")])
    let lostItem = try await repo.stage(lostEdit, entryId: makeId("revoked-entry"), createdAt: makeInstant())

    transport.snapshotResponses[nil] = .success(SnapshotPage(
        records: [serverRecord],
        nextPageToken: nil,
        resumeCursor: "fresh-resume-cursor-after-snapshot"
    ))

    let engine = SyncEngine(
        repository: repo,
        transport: transport,
        tokenProvider: { "token" },
        workspaceId: binding.workspaceId
    )

    transport.changesResponses["expired-cursor-90d"] = .success(ChangesPage(
        changes: [ChangeEvent(sequence: 1, entityId: revoked.metadata.id, kind: .upsert, record: serverRecord)],
        nextCursor: "rejected-position", hasMore: false))
    let beforeRejectedPage = try await repo.snapshot()
    await #expect(throws: SyncError.self) { try await engine.pullChanges() }
    #expect(try await repo.fetchSyncState().cursor == "expired-cursor-90d")
    #expect(try await repo.snapshot() == beforeRejectedPage)
    transport.changesResponses["expired-cursor-90d"] = .failure(.cursorExpired)

    // Pull changes: encounters 410 and automatically recovers via snapshot
    let (pulled, snapshotRecovered) = try await engine.pullChanges()
    #expect(snapshotRecovered == true)
    #expect(pulled == 1)

    // Verify snapshot state
    let snapshot = try await repo.snapshot()
    #expect(snapshot.entity(project.metadata.id)?.confirmed == project)
    #expect(snapshot.entity(session.metadata.id)?.confirmed == session)
    #expect(snapshot.entity(revoked.metadata.id) == nil)
    // 1. Fresh server task is present in confirmed records
    let confirmedTask = try #require(snapshot.entity(makeId("task-server-1")))
    #expect(confirmedTask.confirmedRevision == 10)

    // 2. Local uncommitted draft was NOT discarded! It is still preserved in outbox & draft
    let draftTask = try #require(snapshot.entity(makeId("task-local-draft")))
    #expect(draftTask.draft != nil)
    #expect(snapshot.outbox.count == 2)
    #expect(snapshot.outbox.contains { $0.request.mutationId == makeId("m-local-draft") && $0.state == .pending })
    let withheld = try #require(snapshot.outbox.first { $0.request.mutationId == lostEdit.mutationId })
    #expect(withheld.state == .permissionRequired && withheld.requestBytes == lostItem.requestBytes)

    // 3. Sync cursor is updated to the snapshot resume cursor
    let syncState = try await repo.fetchSyncState()
    #expect(syncState.cursor == "fresh-resume-cursor-after-snapshot")

    try await repo.close()
}

private actor SuspendedWriteTransport: SyncTransport {
    private var resumeSend: CheckedContinuation<Void, Never>?
    private var waitingForSend: CheckedContinuation<Void, Never>?

    func waitForSend() async {
        if resumeSend != nil { return }
        await withCheckedContinuation { waitingForSend = $0 }
    }

    func finishSend() { resumeSend?.resume(); resumeSend = nil }

    func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> {
        await withCheckedContinuation {
            resumeSend = $0
            waitingForSend?.resume()
            waitingForSend = nil
        }
        throw URLError(.networkConnectionLost)
    }

    func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError> {
        throw URLError(.unsupportedURL)
    }

    func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError> {
        throw URLError(.unsupportedURL)
    }
}

@Test func interruptedAccountSendRetainsOriginalBytesAndRetiredEngineCannotSendAgain() async throws {
    let directory = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let binding = syncBinding()
    let repository = try SQLiteRepository(databaseURL: directory.appendingPathComponent("a.sqlite"), binding: binding)
    let command = try MutationRequest(mutationId: makeId("first"), workspaceId: binding.workspaceId, entityId: makeId("entry"),
                                      action: "create_task", expectedRevision: 0, data: ["title": .string("draft")])
    let staged = try await repository.stage(command, entryId: makeId("local"), createdAt: makeInstant())
    let transport = SuspendedWriteTransport()
    let engine = SyncEngine(repository: repository, transport: transport, tokenProvider: { "account-a" }, workspaceId: binding.workspaceId)
    let send = Task { try await engine.syncCycle() }
    await transport.waitForSend()
    let retirement = Task { await engine.invalidate() }
    await transport.finishSend()
    _ = await send.result
    await retirement.value
    let retained = try #require(try await repository.snapshot().outbox.first)
    #expect(retained.requestBytes == staged.requestBytes)
    #expect(retained.state == .pending)
    await #expect(throws: CancellationError.self) { try await engine.syncCycle() }
    try await repository.close()
}

@Test(arguments: [false, true])
func conflictReviewUsesDisplayedRevisionAndSurvivesReopen(deleted: Bool) async throws {
    let directory = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("conflict.sqlite")
    let binding = syncBinding()
    let id = makeId("task")
    let entry = makeId("original-entry")
    func canonical(_ revision: Int64, title: String, deleted: Bool = false) -> DomainRecord {
        let metadata = RecordMetadata(id: id, workspaceId: binding.workspaceId, revision: revision,
            createdAt: makeInstant(), updatedAt: makeInstant(), deletedAt: deleted ? makeInstant() : nil)
        return .task(TaskRecord(metadata: metadata, content: TaskContent(title: title, descriptionMarkdown: "Server notes at revision " + String(revision))))
    }
    var repository = try SQLiteRepository(databaseURL: url, binding: binding)
    try await repository.cacheConfirmed([canonical(1, title: "Original")])
    let request = try MutationRequest(mutationId: makeId("original"), workspaceId: binding.workspaceId, entityId: id,
                                      action: "update_task", expectedRevision: 1, data: ["title": .string("Local")])
    let original = try await repository.stage(request, entryId: entry, createdAt: makeInstant())
    try await repository.cacheConfirmed([canonical(2, title: "Remote")])
    let decision = TaskConflictDecision.reapply(mutationId: makeId("fresh"), entryId: makeId("fresh-entry"), createdAt: makeInstant())
    try await repository.cacheConfirmed([canonical(3, title: "Newer remote", deleted: deleted)])
    await #expect(throws: RepositoryError.revisionConflict) {
        try await repository.resolveConflict(entryId: entry, reviewedRevision: 2, decision: decision)
    }
    try await repository.close()
    repository = try SQLiteRepository(databaseURL: url, binding: binding)
    #expect(try await repository.snapshot().outbox.first?.requestBytes == original.requestBytes)
    if deleted {
        await #expect(throws: RepositoryError.entityDeleted) {
            try await repository.resolveConflict(entryId: entry, reviewedRevision: 3, decision: decision)
        }
        try await repository.resolveConflict(entryId: entry, reviewedRevision: 3, decision: .discard)
        let discarded = try await repository.snapshot()
        #expect(discarded.outbox.isEmpty)
        #expect(discarded.entity(id)?.isDeleted == true && discarded.entity(id)?.draft == nil)
    } else {
        try await repository.resolveConflict(entryId: entry, reviewedRevision: 3, decision: decision)
        let rebased = try await repository.snapshot()
        let replacement = try #require(rebased.outbox.first)
        #expect(rebased.outbox.count == 1 && replacement.state == .pending)
        #expect(replacement.request.expectedRevision == 3 && replacement.request.mutationId == makeId("fresh"))
        #expect(replacement.request.data == request.data && replacement.requestBytes != original.requestBytes)
        guard case let .task(draft)? = rebased.entity(id)?.draft else { throw RepositoryError.missingReference }
        #expect(draft.title == "Local" && draft.descriptionMarkdown == "Server notes at revision 3")
        try await repository.cacheConfirmed([canonical(4, title: "Final server title")])
        try await repository.resolveConflict(entryId: replacement.clientEntryId, reviewedRevision: 4, decision: .discard)
        #expect(try await repository.snapshot().entity(id)?.confirmed == canonical(4, title: "Final server title"))
        #expect(try await repository.snapshot().outbox.isEmpty)
    }
    try await repository.close()
}

@Test(arguments: [false, true])
func offlineSessionWaitsForItsTaskButIndependentTasksProceed(rejected: Bool) async throws {
    let binding = syncBinding()
    let repo = InMemoryRepository(binding: binding)
    let transport = MockSyncTransport()
    func add(_ id: String) async throws {
        let request = try MutationRequest(mutationId: makeId("m-" + id), workspaceId: binding.workspaceId,
            entityId: makeId(id), action: "create_task", expectedRevision: 0, data: ["title": .string(id)])
        try await repo.stage(request, entryId: makeId("e-" + id), createdAt: makeInstant())
    }
    try await add("research")
    let session = try MutationRequest(mutationId: makeId("m-work"), workspaceId: binding.workspaceId,
        entityId: makeId("work"), action: "create_session", expectedRevision: 0,
        data: ["taskId": .string("research"), "timing": .object(["kind": .string("resolved"),
            "startAt": .string("2027-01-15T10:00:00Z"), "endAt": .string("2027-01-15T11:00:00Z"),
            "timeZoneId": .string("UTC")])])
    try await repo.stage(session, entryId: makeId("e-work"), createdAt: makeInstant())
    try await add("errand")
    if rejected {
        transport.pushResponses[makeId("m-research")] = .failure(.conflict(code: "conflict", message: "Rejected", deletedRevision: nil))
    }
    let engine = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    _ = try await engine.drainOutbox()
    _ = try await engine.drainOutbox()
    let sent = transport.pushedRequests.map(\.entityId.rawValue)
    #expect(sent == (rejected ? ["research", "errand"] : ["research", "work", "errand"]))
    let remaining = await repo.snapshot().outbox
    #expect(remaining.map(\.state) == (rejected ? [.conflict, .pending] : []))
}

@Test(arguments: [false, true])
func discardingRejectedTaskDoesNotSendSessionsToCollidingRecord(collision: Bool) async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("collision.sqlite")
    let binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let task = try MutationRequest(mutationId: makeId("m-create"), workspaceId: binding.workspaceId,
        entityId: makeId("draft"), action: "create_task", expectedRevision: 0, data: ["title": .string("Local")])
    let session = try MutationRequest(mutationId: makeId("m-work"), workspaceId: binding.workspaceId,
        entityId: makeId("work"), action: "create_session", expectedRevision: 0,
        data: ["taskId": .string("draft"), "timing": .object(["kind": .string("resolved"),
            "startAt": .string("2027-01-15T10:00:00Z"), "endAt": .string("2027-01-15T11:00:00Z"),
            "timeZoneId": .string("UTC")])])
    try await repo.captureTask(task, taskEntryId: makeId("e-create"), session: session,
        sessionEntryId: makeId("e-work"), createdAt: makeInstant())
    let bytes = try await repo.snapshot().outbox.last?.requestBytes
    try await repo.transition(makeId("e-create"), to: .conflict, error: nil)
    if collision {
        let metadata = RecordMetadata(id: task.entityId, workspaceId: binding.workspaceId,
            revision: 1, createdAt: makeInstant(), updatedAt: makeInstant())
        try await repo.cacheConfirmed([.task(TaskRecord(metadata: metadata, content: TaskContent(title: "Other")))])
    }
    try await repo.resolveConflict(entryId: makeId("e-create"), reviewedRevision: collision ? 1 : 0, decision: .discard)
    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let after = try await reopened.snapshot()
    #expect(after.taskProjections.map(\.content.title) == (collision ? ["Other"] : []))
    #expect(after.scheduleProjection.sessions.isEmpty)
    #expect(after.outbox.count == 1)
    #expect(after.outbox.first?.requestBytes == bytes)
    #expect(after.outbox.first?.hasUnavailableSessionTask == true)
    try await reopened.resolveConflict(entryId: makeId("e-work"), reviewedRevision: 0, decision: .discard)
    #expect(try await reopened.snapshot().outbox.isEmpty)
    try await reopened.close()
}

@Test(arguments: [false, true])
func offlineProjectHoldsTicketAndSessionAcrossRelaunch(permissionDenied: Bool) async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("offline-project.sqlite")
    let binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let transport = MockSyncTransport()
    func request(_ id: String, _ action: String, _ fields: JSONObject) throws -> MutationRequest {
        try MutationRequest(mutationId: makeId("m-" + id), workspaceId: binding.workspaceId,
            entityId: makeId(id), action: action, expectedRevision: 0, data: fields)
    }
    let project = try request("research", "create_project", ["title": .string("Research")])
    let ticket = try request("map", "create_task", ["title": .string("Map"), "projectId": .string("research")])
    let block = try request("block", "create_session", ["taskId": .string("map"), "timing": .object([
        "kind": .string("resolved"), "startAt": .string("2027-01-15T10:00:00Z"),
        "endAt": .string("2027-01-15T11:00:00Z"), "timeZoneId": .string("UTC")])])
    let errand = try request("errand", "create_task", ["title": .string("Errand")])
    try await repo.stage(project, entryId: makeId("e-project"), createdAt: makeInstant())
    try await repo.captureTask(ticket, taskEntryId: makeId("e-map"), session: block,
        sessionEntryId: makeId("e-block"), createdAt: makeInstant())
    try await repo.stage(errand, entryId: makeId("e-errand"), createdAt: makeInstant())
    let original = try await repo.snapshot().outbox
    transport.pushResponses[project.mutationId] = .failure(permissionDenied
        ? .permissionRequired(code: "denied", message: "Access required")
        : .conflict(code: "conflict", message: "Rejected", deletedRevision: nil))
    func engine(_ store: SQLiteRepository) -> SyncEngine {
        SyncEngine(repository: store, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    }
    let first = try await engine(repo).drainOutbox()
    #expect(first.pushedCount == 1 && first.blockedReason != nil)
    #expect(transport.pushedRequests == [project, errand])
    try await repo.close()

    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let sync = engine(reopened)
    _ = try await sync.drainOutbox()
    #expect(transport.pushedRequests == [project, errand])
    let held = try await reopened.snapshot()
    #expect(held.outbox.map(\.state) == [permissionDenied ? .permissionRequired : .conflict, .pending, .pending])
    #expect(held.outbox.map(\.attempts) == [1, 0, 0])
    #expect(held.outbox.map(\.requestBytes) == original.prefix(3).map(\.requestBytes))
    #expect(held.scheduleProjection.sessions.count == 1)

    transport.pushResponses[project.mutationId] = nil
    try await reopened.resolveConflict(entryId: makeId("e-project"), reviewedRevision: 0, decision: .retryProjectCreation)
    #expect(try await sync.drainOutbox().pushedCount == 3)
    #expect(try await sync.drainOutbox().pushedCount == 0)
    #expect(transport.pushedRequests == [project, errand, project, ticket, block])
    #expect(Array(transport.pushedBytes.suffix(3)) == original.prefix(3).map(\.requestBytes))
    let done = try await reopened.snapshot()
    #expect(done.outbox.isEmpty)
    #expect(done.entities.count == 4)
    #expect(done.entities.allSatisfy { $0.confirmedRevision == 1 && $0.draft == nil })
    #expect(done.taskProjections.first { $0.id == ticket.entityId }?.content.projectId == project.entityId)
    #expect(done.scheduleProjection.sessions.map(\.taskId) == [ticket.entityId])
    try await reopened.close()
}

@Test func expandedCoverageReplacesTaskOnlyCursorAfterUpgrade() async throws {
    let binding = syncBinding()
    let repo = InMemoryRepository(binding: binding)
    let pending = try MutationRequest(mutationId: makeId("new"), workspaceId: binding.workspaceId, entityId: makeId("local"),
        action: "create_task", expectedRevision: 0, data: ["title": .string("Keep")])
    let item = try await repo.stage(pending, entryId: makeId("entry"), createdAt: makeInstant())
    await repo.saveSyncCursor("task-only", acquiredAt: makeInstant())
    let transport = MockSyncTransport()
    let full: Set<EntityKind> = [.task, .project, .workSession]
    transport.requestedCoverage = full
    transport.changesResponses["task-only"] = .failure(.permissionRequired(code: "scope", message: "Wrong cursor scope"))
    let sync = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    // A partial response cannot replace the old position or grant full coverage.
    await #expect(throws: SyncError.self) { try await sync.pullChanges() }
    #expect(await repo.fetchSyncState().cursor == "task-only")
    transport.snapshotResponses[nil] = .success(SnapshotPage(records: [], nextPageToken: nil, resumeCursor: "full", coverage: full))
    #expect(try await sync.pullChanges().snapshotRecovered)
    #expect(await repo.snapshot().syncCoverage == full)
    #expect(await repo.snapshot().outbox == [item])
    #expect(await repo.fetchSyncState().cursor == "full")
    #expect(try await sync.pullChanges().snapshotRecovered == false)
}

@Test func deletionSplitAcrossPagesNeverCommitsDanglingReferences() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding()
    let url = root.appendingPathComponent("pages.sqlite")
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    func metadata(_ id: String, deleted: Bool) -> RecordMetadata {
        RecordMetadata(id: makeId(id), workspaceId: binding.workspaceId, revision: deleted ? 2 : 1,
            createdAt: makeInstant(), updatedAt: makeInstant(), deletedAt: deleted ? makeInstant() : nil)
    }
    func records(deleted: Bool) -> [DomainRecord] {
        [.task(TaskRecord(metadata: metadata("ticket", deleted: deleted), content: TaskContent(title: "Map"))),
         .session(WorkSessionRecord(metadata: metadata("session", deleted: deleted), content: SessionContent(
            taskId: makeId("ticket"), timing: .resolved(startAt: makeInstant(), endAt: makeInstant("2026-11-10T13:00:00Z"), timeZoneId: "UTC"))))]
    }
    try await repo.resetCoveredSnapshot(records: records(deleted: false), coverage: [.task, .project, .workSession],
        resumeCursor: "before", acquiredAt: makeInstant())
    let transport = MockSyncTransport()
    let sync = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    let removed = records(deleted: true)
    let events = removed.enumerated().map { ChangeEvent(sequence: Int64($0.offset + 1), entityId: $0.element.metadata.id, kind: .tombstone, record: $0.element) }
    transport.changesResponses["before"] = .success(ChangesPage(changes: [events[0]], nextCursor: "between", hasMore: true))
    transport.changesResponses["between"] = .failure(.networkUnavailable("interrupted"))
    await #expect(throws: SyncError.networkUnavailable("interrupted")) { try await sync.pullChanges() }
    #expect(try await repo.fetchSyncState().cursor == "before")
    #expect(try await repo.snapshot().scheduleProjection.sessions.count == 1)
    transport.changesResponses["between"] = .success(ChangesPage(changes: [events[1]], nextCursor: "after", hasMore: false))
    #expect(try await sync.pullChanges().pulledCount == 2)
    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    #expect(try await reopened.fetchSyncState().cursor == "after")
    #expect(try await reopened.snapshot().entities.filter(\.isDeleted).count == 2)
    try await reopened.close()
}

@Test(arguments: [false, true])
func repeatedChangePositionCannotRewindCursor(repeatedSequence: Bool) async throws {
    let binding = syncBinding()
    let repo = InMemoryRepository(binding: binding)
    await repo.saveSyncCursor("a", acquiredAt: makeInstant())
    let transport = MockSyncTransport()
    let sync = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    func page(_ position: Int64, _ next: String, more: Bool) -> Result<ChangesPage, SyncError> {
        let meta = RecordMetadata(id: makeId("task"), workspaceId: binding.workspaceId,
            revision: position, createdAt: makeInstant(), updatedAt: makeInstant())
        let record = DomainRecord.task(TaskRecord(metadata: meta, content: TaskContent(title: "Ticket")))
        return .success(ChangesPage(changes: [ChangeEvent(sequence: position, entityId: meta.id, kind: .upsert, record: record)],
            nextCursor: next, hasMore: more))
    }
    transport.changesResponses["a"] = page(1, "b", more: true)
    transport.changesResponses["b"] = page(repeatedSequence ? 1 : 2, repeatedSequence ? "c" : "a", more: false)
    await #expect(throws: SyncError.self) { try await sync.pullChanges() }
    #expect(await repo.fetchSyncState().cursor == "b")
    #expect(await repo.snapshot().entity(makeId("task"))?.confirmedRevision == 1)
}

@Test(arguments: [false, true])
func deletedProjectPreservesConflictingTaskEditAcrossReopen(snapshotReset: Bool) async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding(), url = root.appendingPathComponent("deleted-project.sqlite")
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    func metadata(_ id: String, revision: Int64, deleted: Bool = false) -> RecordMetadata {
        RecordMetadata(id: makeId(id), workspaceId: binding.workspaceId, revision: revision,
            createdAt: makeInstant(), updatedAt: makeInstant(), deletedAt: deleted ? makeInstant() : nil)
    }
    let project = DomainRecord.project(ProjectRecord(metadata: metadata("p", revision: 1), content: ProjectContent(title: "Project")))
    let ticket = DomainRecord.task(TaskRecord(metadata: metadata("t", revision: 1), content: TaskContent(title: "Original", projectId: makeId("p"))))
    let coverage: Set<EntityKind> = [.task, .project, .workSession]
    try await repo.resetCoveredSnapshot(records: [project, ticket], coverage: coverage, resumeCursor: "old", acquiredAt: makeInstant())
    let request = try MutationRequest(mutationId: makeId("m-edit"), workspaceId: binding.workspaceId,
        entityId: makeId("t"), action: "update_task", expectedRevision: 1, data: ["title": .string("My draft")])
    let edit = try await repo.stage(request, entryId: makeId("e-edit"), createdAt: makeInstant())
    let removed = DomainRecord.project(ProjectRecord(metadata: metadata("p", revision: 2, deleted: true), content: ProjectContent(title: "Project")))
    let moved = DomainRecord.task(TaskRecord(metadata: metadata("t", revision: 2), content: TaskContent(title: "Remote")))
    let transport = MockSyncTransport()
    if snapshotReset {
        transport.changesResponses["old"] = .failure(.cursorExpired)
        transport.snapshotResponses[nil] = .success(SnapshotPage(records: [moved], nextPageToken: nil,
            resumeCursor: "new", coverage: coverage))
    } else {
        transport.changesResponses["old"] = .success(ChangesPage(changes: [
            ChangeEvent(sequence: 2, entityId: makeId("p"), kind: .tombstone, record: removed)
        ], nextCursor: "between", hasMore: true))
        transport.changesResponses["between"] = .success(ChangesPage(changes: [
            ChangeEvent(sequence: 3, entityId: makeId("t"), kind: .upsert, record: moved)
        ], nextCursor: "new", hasMore: false))
    }
    let sync = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    _ = try await sync.pullChanges()
    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let saved = try await reopened.snapshot()
    #expect(try await reopened.fetchSyncState().cursor == "new")
    #expect(saved.entity(makeId("t"))?.confirmed == moved)
    #expect(saved.taskProjections.first?.content.projectId == nil)
    #expect(saved.outbox.count == 1)
    #expect(saved.outbox.first?.state == .conflict)
    #expect(saved.outbox.first?.requestBytes == edit.requestBytes)
    try await reopened.resolveConflict(entryId: edit.clientEntryId, reviewedRevision: 2,
        decision: .reapply(mutationId: makeId("reviewed"), entryId: makeId("reviewed-entry"), createdAt: makeInstant()))
    let reviewed = try await reopened.snapshot()
    #expect(reviewed.taskProjections.first?.content.title == "My draft")
    #expect(reviewed.taskProjections.first?.content.projectId == nil)
    #expect(reviewed.outbox.first?.request.expectedRevision == 2)
    try await reopened.close()
}

@Test func collidingProjectNeverInheritsLocalTicketsOrSessions() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding(), url = root.appendingPathComponent("collision.sqlite")
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let project = try MutationRequest(mutationId: makeId("m-p"), workspaceId: binding.workspaceId,
        entityId: makeId("p"), action: "create_project", expectedRevision: 0, data: ["title": .string("Local")])
    let ticket = try MutationRequest(mutationId: makeId("m-t"), workspaceId: binding.workspaceId,
        entityId: makeId("t"), action: "create_task", expectedRevision: 0,
        data: ["title": .string("Private draft"), "projectId": .string("p")])
    let block = try MutationRequest(mutationId: makeId("m-s"), workspaceId: binding.workspaceId,
        entityId: makeId("s"), action: "create_session", expectedRevision: 0,
        data: ["taskId": .string("t"), "timing": .object(["kind": .string("resolved"),
            "startAt": .string("2027-01-15T10:00:00Z"), "endAt": .string("2027-01-15T11:00:00Z"),
            "timeZoneId": .string("UTC")])])
    try await repo.stage(project, entryId: makeId("p-entry"), createdAt: makeInstant())
    try await repo.captureTask(ticket, taskEntryId: makeId("t-entry"), session: block, sessionEntryId: makeId("s-entry"), createdAt: makeInstant())
    let originals = try await repo.snapshot().outbox.dropFirst().map(\.requestBytes)
    let metadata = RecordMetadata(id: makeId("p"), workspaceId: binding.workspaceId, revision: 1, createdAt: makeInstant(), updatedAt: makeInstant())
    try await repo.cacheConfirmed([.project(ProjectRecord(metadata: metadata, content: ProjectContent(title: "Unrelated")))])
    await #expect(throws: RepositoryError.invalidTransition) {
        try await repo.resolveConflict(entryId: makeId("p-entry"), reviewedRevision: 0, decision: .retryProjectCreation)
    }
    try await repo.resolveConflict(entryId: makeId("p-entry"), reviewedRevision: 1, decision: .discard)
    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let transport = MockSyncTransport()
    let sync = SyncEngine(repository: reopened, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    _ = try await sync.drainOutbox()
    #expect(transport.pushedRequests.isEmpty)
    let saved = try await reopened.snapshot()
    #expect(saved.taskProjections.isEmpty)
    #expect(saved.scheduleProjection.sessions.isEmpty)
    #expect(saved.outbox.map(\.requestBytes) == originals)
    #expect(saved.outbox.first?.hasUnavailableProject == true)
    #expect(saved.outbox.last?.hasUnavailableSessionTask == true)
    for item in saved.outbox {
        try await reopened.resolveConflict(entryId: item.clientEntryId, reviewedRevision: 0, decision: .discard)
    }
    #expect(try await reopened.snapshot().outbox.isEmpty)
    try await reopened.close()
}

@Test(arguments: [false, true])
func permissionRecoveryAfterRestartRequiresExplicitRetry(edit: Bool) async throws {
    let dir = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("access.sqlite"), binding = syncBinding()
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let id = makeId("task"), entry = makeId("entry")
    if edit {
        let meta = RecordMetadata(id: id, workspaceId: binding.workspaceId, revision: 1, createdAt: makeInstant(), updatedAt: makeInstant())
        try await repo.cacheConfirmed([.task(TaskRecord(metadata: meta, content: TaskContent(title: "Original")))])
    }
    try await repo.saveSyncCursor("stable", acquiredAt: makeInstant())
    let request = try MutationRequest(mutationId: makeId("mutation"), workspaceId: binding.workspaceId, entityId: id,
        action: edit ? "update_task" : "create_task", expectedRevision: edit ? 1 : 0, data: ["title": .string("Local")])
    let original = try await repo.stage(request, entryId: entry, createdAt: makeInstant())
    let transport = MockSyncTransport()
    transport.pushResponses[request.mutationId] = .failure(.permissionRequired(code: "permission_denied", message: "Denied"))
    let engine = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    guard case .permissionRequired = try await engine.syncCycle() else { Issue.record("Missing initial denial"); return }
    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let next = SyncEngine(repository: reopened, transport: transport, tokenProvider: { "restored" }, workspaceId: binding.workspaceId)
    transport.pushResponses.removeAll()
    if case .permissionRequired = try await next.syncCycle() {} else { Issue.record("Foreground poll hid a blocked change") }
    #expect(transport.pushedBytes == [original.requestBytes])
    await #expect(throws: RepositoryError.self) {
        try await reopened.resolveConflict(entryId: entry, reviewedRevision: 99, decision: .retryAfterPermission)
    }
    try await reopened.resolveConflict(entryId: entry, reviewedRevision: request.expectedRevision, decision: .retryAfterPermission)
    let queued = try #require(try await reopened.snapshot().outbox.first)
    #expect(queued.state == .pending && queued.attempts == 1 && queued.lastError == nil)
    #expect(queued.requestBytes == original.requestBytes && queued.clientEntryId == entry)
    #expect(try await next.syncCycle() == .completed(pushedCount: 1, pulledCount: 0))
    #expect(try await next.syncCycle() == .completed(pushedCount: 0, pulledCount: 0))
    #expect(transport.pushedBytes == [original.requestBytes, original.requestBytes])
    let result = try await reopened.snapshot()
    #expect(result.outbox.isEmpty && result.entity(id)?.draft == nil)
    #expect(result.entity(id)?.confirmedRevision == request.expectedRevision + 1)
    try await reopened.close()
}

@Test func deniedCaptureDiscardPreservesDependentSession() async throws {
    let binding = syncBinding(), repo = InMemoryRepository(binding: binding)
    let task = try MutationRequest(mutationId: makeId("mt"), workspaceId: binding.workspaceId, entityId: makeId("task"),
        action: "create_task", expectedRevision: 0, data: ["title": .string("Offline")])
    let session = try MutationRequest(mutationId: makeId("ms"), workspaceId: binding.workspaceId, entityId: makeId("session"),
        action: "create_session", expectedRevision: 0, data: ["taskId": .string("task"), "timing": .object([
            "kind": .string("resolved"), "startAt": .string("2027-01-15T10:00:00Z"),
            "endAt": .string("2027-01-15T11:00:00Z"), "timeZoneId": .string("UTC")])])
    try await repo.captureTask(task, taskEntryId: makeId("et"), session: session, sessionEntryId: makeId("es"), createdAt: makeInstant())
    let before = try #require(try await repo.snapshot().outbox.last)
    try await repo.transition(makeId("et"), to: .permissionRequired, error: nil)
    try await repo.resolveConflict(entryId: makeId("et"), reviewedRevision: 0, decision: .discard)
    let result = try await repo.snapshot()
    #expect(result.entities.isEmpty && result.outbox.count == 1)
    #expect(result.outbox.first?.requestBytes == before.requestBytes)
    #expect(result.outbox.first?.hasUnavailableSessionTask == true)
}

private final class DeniedMutationProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "denied.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let status = Int(url.pathComponents[1]) ?? 409
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let body: String
        if url.path.contains("/retired/") {
            body = #"{"code":"invalid_request","snapshotRequired":true,"retryable":false}"#
        } else if url.path.contains("/missing-route/") {
            body = #"{"code":"not_found","message":"Route not found","retryable":false}"#
        } else if status == 404 {
            body = #"{"code":"not_found","message":"Resource unavailable","retryable":false}"#
        } else {
            body = #"{"code":"private-diagnostic","message":"private-diagnostic","deletedRevision":3}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test(arguments: ["400/retired", "400/invalid", "403/retired"])
func onlyExplicitCursorResetStartsRecovery(path: String) async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DeniedMutationProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://denied.invalid/\(path)")!, session: session)
    let response = try await transport.fetchChanges(workspaceId: syncBinding().workspaceId,
        cursor: "old", limit: 100, bearerToken: "fixture")
    guard case let .failure(error) = response else { Issue.record("Expected rejected position"); return }
    #expect((error == .cursorExpired) == (path == "400/retired"))
}

@Test func missingGatewayRoutePreservesPendingMutation() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DeniedMutationProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://denied.invalid/404/missing-route")!, session: session)
    let binding = syncBinding(), repo = InMemoryRepository(binding: binding)
    let request = try MutationRequest(mutationId: makeId("route"), workspaceId: binding.workspaceId,
        entityId: makeId("route-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("Saved")])
    let entry = try await repo.stage(request, entryId: makeId("route-entry"), createdAt: makeInstant())
    let engine = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    await #expect(throws: SyncError.serverError(statusCode: 404, message: "HTTP 404")) { try await engine.drainOutbox() }
    let row = try #require(await repo.snapshot().outbox.first)
    #expect(row.state == .pending)
    #expect(row.requestBytes == entry.requestBytes)
}

@Test func missingProposalOnlyTerminatesTheQueuedDecision() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DeniedMutationProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://denied.invalid/404")!, session: session)
    let pending = PendingProposalDecision(proposalId: makeId("removed"), requestBytes: Data("{}".utf8))
    do {
        _ = try await transport.proposalDecisions(pending, bearerToken: "fixture")
        Issue.record("Expected a missing proposal")
    } catch SyncError.conflict(let code, _, _) {
        #expect(code == "not_found")
    }
    do {
        _ = try await transport.ownerReviews(workspaceId: syncBinding().workspaceId, bearerToken: "fixture")
        Issue.record("Expected a failed list request")
    } catch SyncError.serverError(let status, _) {
        #expect(status == 404)
    }
}

@Test(arguments: [403, 404, 409])
func rejectedMutationDoesNotCacheGatewayDiagnostics(status: Int) async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DeniedMutationProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let binding = syncBinding(), repo = InMemoryRepository(binding: binding)
    let request = try MutationRequest(mutationId: makeId("test"), workspaceId: binding.workspaceId, entityId: makeId("test-task"),
        action: "create_task", expectedRevision: 0, data: ["title": .string("Saved")])
    try await repo.stage(request, entryId: makeId("entry"), createdAt: makeInstant())
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://denied.invalid/\(status)")!, session: session)
    let engine = SyncEngine(repository: repo, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    let result = try #require(try await engine.drainOutbox().blockedReason)
    let row = try #require(try await repo.snapshot().outbox.first)
    #expect(row.state == (status == 403 ? OutboxState.permissionRequired : .conflict))
    #expect(!String(describing: result).contains("private-diagnostic"))
    let stored = try #require(row.lastError)
    #expect(!String(describing: stored).contains("private-diagnostic"))
}

@Test(arguments: [400, 422])
func permanentRejectionDoesNotWedgeUnrelatedWork(status: Int) async throws {
    let binding = syncBinding(), store = InMemoryRepository(binding: binding)
    let transport = MockSyncTransport()
    let engine = SyncEngine(repository: store, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    try await store.saveSyncCursor("before", acquiredAt: makeInstant())
    transport.changesResponses["before"] = .success(ChangesPage(changes: [], nextCursor: "after", hasMore: false))
    for key in ["bad", "good"] {
        let command = try MutationRequest(mutationId: makeId(key), workspaceId: binding.workspaceId, entityId: makeId(key),
            action: "create_task", expectedRevision: 0, data: ["title": .string(key)])
        try await store.stage(command, entryId: makeId("e-" + key), createdAt: makeInstant())
    }
    let original = try #require(try await store.snapshot().outbox.first)
    transport.pushResponses[makeId("bad")] = .failure(.serverError(statusCode: status, message: "invalid"))
    for _ in 0..<2 {
        guard case .conflictEncountered = try await engine.syncCycle() else { Issue.record("No review status"); return }
    }
    #expect(transport.pushedRequests.map(\.entityId) == [makeId("bad"), makeId("good")])
    #expect(try await store.fetchSyncState().cursor == "after")
    let held = try #require(try await store.snapshot().outbox.first)
    #expect(held.state == .conflict && held.requestBytes == original.requestBytes && held.attempts == 1)
    try await store.resolveConflict(entryId: held.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(try await store.snapshot().outbox.isEmpty)
}

@Test(arguments: ["none", "feed", "snapshot"])
func repeatedServerErrorDefersOnlyParentAndKeepsExactRequestsDurable(observation: String) async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("bounded-retry.sqlite")
    let binding = syncBinding()
    let initial = makeInstant()
    var repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let project = makeId("retry-project"), ticket = makeId("retry-ticket")
    let projectRequest = try MutationRequest(mutationId: makeId("retry-project-once"), workspaceId: binding.workspaceId,
        entityId: project, action: "create_project", expectedRevision: 0, data: ["title": .string("Project")])
    let task = try MutationRequest(mutationId: makeId("retry-ticket-once"), workspaceId: binding.workspaceId,
        entityId: ticket, action: "create_task", expectedRevision: 0, data: ["title": .string("Ticket"), "projectId": .string(project.rawValue)])
    let timing: JSONObject = ["kind": .string("resolved"), "startAt": .string("2026-11-11T12:00:00Z"),
        "endAt": .string("2026-11-11T13:00:00Z"), "timeZoneId": .string("UTC")]
    let session = try MutationRequest(mutationId: makeId("retry-session-once"), workspaceId: binding.workspaceId,
        entityId: makeId("retry-session"), action: "create_session", expectedRevision: 0,
        data: ["taskId": .string(ticket.rawValue), "timing": .object(timing)])
    let unrelated = try MutationRequest(mutationId: makeId("retry-errand-once"), workspaceId: binding.workspaceId,
        entityId: makeId("retry-errand"), action: "create_task", expectedRevision: 0, data: ["title": .string("Errand")])
    for command in [projectRequest, task, session, unrelated] {
        _ = try await repo.stage(command, entryId: command.mutationId, createdAt: initial)
    }
    let bytes = try await repo.snapshot().outbox.map(\.requestBytes)
    let transport = MockSyncTransport()
    transport.pushResponses[projectRequest.mutationId] = .failure(.serverError(statusCode: 503, message: "Synthetic failure"))
    let first = SyncEngine(repository: repo, transport: transport, tokenProvider: { "token" }, workspaceId: binding.workspaceId, clock: { initial })
    await #expect(throws: SyncError.self) { try await first.drainOutbox() }
    let isolated = try await first.drainOutbox()
    #expect(isolated.pushedCount == 1)
    guard case .retryDeferred = isolated.blockedReason else { Issue.record("Expected a scheduled retry"); return }
    #expect(transport.pushedRequests.map(\.entityId) == [project, project, unrelated.entityId])
    // A response can be lost after commit. Observing the same ID does not
    // prove ownership of the create. Only its idempotent receipt can do that.
    let observed = DomainRecord.project(ProjectRecord(metadata: RecordMetadata(
        id: project, workspaceId: binding.workspaceId, revision: 1, createdAt: initial, updatedAt: initial),
        content: ProjectContent(title: "Project")))
    if observation == "feed" {
        try await repo.cacheConfirmed([observed])
    } else if observation == "snapshot" {
        try await repo.resetCoveredSnapshot(records: [observed], coverage: [.project],
            resumeCursor: "observed", acquiredAt: initial)
    }
    let deferred = try await repo.snapshot()
    #expect(deferred.outbox.first?.state == .pending)
    #expect(deferred.outbox.map(\.requestBytes) == Array(bytes.prefix(3)))
    try await repo.close()
    repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let restarted = SyncEngine(repository: repo, transport: transport, tokenProvider: { "token" }, workspaceId: binding.workspaceId, clock: { initial })
    #expect(try await restarted.drainOutbox().pushedCount == 0)
    #expect(transport.pushedRequests.count == 3)

    transport.pushResponses.removeValue(forKey: projectRequest.mutationId)
    let later = Instant(date: initial.date.addingTimeInterval(600))
    let recovered = SyncEngine(repository: repo, transport: transport, tokenProvider: { "token" },
                               workspaceId: binding.workspaceId, clock: { later })
    #expect(try await recovered.drainOutbox().pushedCount == 3)
    #expect(transport.pushedRequests.map(\.entityId) == [project, project, unrelated.entityId, project, ticket, session.entityId])
    #expect(transport.pushedBytes == [bytes[0], bytes[0], bytes[3], bytes[0], bytes[1], bytes[2]])
    #expect(try await repo.snapshot().outbox.isEmpty)
    try await repo.close()
}

@Test func expiredCanonicalReceiptStaysInReviewWhileUnrelatedWriteDrains() async throws {
    let binding = syncBinding()
    let repository = InMemoryRepository(binding: binding)
    let transport = MockSyncTransport()
    let expired = try MutationRequest(mutationId: makeId("expired-operation"), workspaceId: binding.workspaceId,
        entityId: makeId("unknown-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("Unknown outcome")])
    let independent = try MutationRequest(mutationId: makeId("independent-operation"), workspaceId: binding.workspaceId,
        entityId: makeId("new-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("New task")])
    let queued = try await repository.stage(expired, entryId: expired.mutationId, createdAt: makeInstant())
    _ = try await repository.stage(independent, entryId: independent.mutationId, createdAt: makeInstant())
    transport.pushResponses[expired.mutationId] = .failure(.serverError(statusCode: 410, message: "Synthetic expired receipt"))
    let sync = SyncEngine(repository: repository, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    let result = try await sync.drainOutbox()
    #expect(result.pushedCount == 1)
    guard case .conflictEncountered(expired.mutationId, "receipt_expired", _) = result.blockedReason else {
        Issue.record("Expired receipt needs explicit review")
        return
    }
    let snapshot = await repository.snapshot()
    #expect(snapshot.outbox.first?.requestBytes == queued.requestBytes)
    #expect(snapshot.outbox.first?.state == .conflict)
    await sync.invalidate()
    await #expect(throws: CancellationError.self) { try await sync.drainOutbox() }
    #expect(transport.pushedRequests.count == 2)
}

private actor SyncRenewalCount {
    var value = 0
    func record() { value += 1 }
}

@Test(arguments: [true, false])
func unauthorizedSyncRenewsOnceAndReusesOriginalBytes(recovers: Bool) async throws {
    let binding = syncBinding()
    let repository = InMemoryRepository(binding: binding)
    let command = try MutationRequest(mutationId: makeId("renew-mutation"), workspaceId: binding.workspaceId,
        entityId: makeId("renew-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("Pending after 401")])
    let saved = try await repository.stage(command, entryId: command.mutationId, createdAt: makeInstant())
    let transport = MockSyncTransport()
    transport.pushResponses[command.mutationId] = .failure(.unauthorized)
    let renewal = SyncRenewalCount()
    let sync = SyncEngine(repository: repository, transport: transport, tokenProvider: { "synthetic" },
                          workspaceId: binding.workspaceId, renewCredentials: {
        await renewal.record()
        if recovers { transport.pushResponses.removeValue(forKey: command.mutationId) }
    })
    if recovers {
        _ = try await sync.syncCycle()
        #expect(await repository.snapshot().outbox.isEmpty)
    } else {
        await #expect(throws: SyncError.unauthorized) { try await sync.syncCycle() }
        let draft = await repository.snapshot().outbox.first
        #expect(draft?.state == .pending)
        #expect(draft?.requestBytes == saved.requestBytes)
    }
    #expect(await renewal.value == 1)
    #expect(transport.pushedBytes == [saved.requestBytes, saved.requestBytes])
}

@Test(arguments: [false, true])
func queuedChildSurvivesRemoteParentLoss(snapshot: Bool) async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding()
    let url = root.appendingPathComponent("child.sqlite")
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    func parent(deleted: Bool) -> DomainRecord {
        .task(TaskRecord(metadata: RecordMetadata(id: makeId("parent"), workspaceId: binding.workspaceId,
            revision: deleted ? 2 : 1, createdAt: makeInstant(), updatedAt: makeInstant(),
            deletedAt: deleted ? makeInstant() : nil), content: TaskContent(title: "Parent")))
    }
    try await repo.cacheConfirmed([parent(deleted: false)])
    let request = try MutationRequest(mutationId: makeId("child-once"), workspaceId: binding.workspaceId,
        entityId: makeId("child"), action: "create_task", expectedRevision: 0,
        data: ["title": .string("Child"), "parentId": .string("parent")])
    let entry = try await repo.stage(request, entryId: makeId("child-entry"), createdAt: makeInstant())
    if snapshot {
        try await repo.resetCoveredSnapshot(records: [], coverage: [.task, .project, .workSession],
            resumeCursor: "after", acquiredAt: makeInstant())
    } else {
        try await repo.cacheConfirmed([parent(deleted: true)])
    }
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let row = try #require(try await reopened.snapshot().outbox.first)
    #expect(row.state == .conflict)
    #expect(row.requestBytes == entry.requestBytes)
    try await reopened.resolveConflict(entryId: row.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(try await reopened.snapshot().outbox.isEmpty)
}


@Test(arguments: [false, true])
func reducedTaskCoverageQuarantinesOnlyOrphanedSessions(incremental: Bool) async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding()
    let url = root.appendingPathComponent("coverage.sqlite")
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    func metadata(_ id: String, deleted: Bool = false) -> RecordMetadata {
        RecordMetadata(id: makeId(id), workspaceId: binding.workspaceId, revision: deleted ? 2 : 1,
            createdAt: makeInstant(), updatedAt: makeInstant(), deletedAt: deleted ? makeInstant() : nil)
    }
    let orphanParent = DomainRecord.task(TaskRecord(metadata: metadata("parent"), content: TaskContent(title: "Parent")))
    let survivor = DomainRecord.task(TaskRecord(metadata: metadata("survivor"), content: TaskContent(title: "Survivor")))
    let timing = SessionTiming.resolved(startAt: makeInstant(), endAt: makeInstant("2026-11-10T13:00:00Z"), timeZoneId: "UTC")
    let orphan = DomainRecord.session(WorkSessionRecord(metadata: metadata("orphan"), content: SessionContent(taskId: makeId("parent"), timing: timing)))
    let retained = DomainRecord.session(WorkSessionRecord(metadata: metadata("retained"), content: SessionContent(taskId: makeId("survivor"), timing: timing)))
    let coverage: Set<EntityKind> = [.task, .project, .workSession]
    try await repo.resetCoveredSnapshot(records: [orphanParent, survivor, orphan, retained], coverage: coverage,
        resumeCursor: "full", acquiredAt: makeInstant())
    let edit = try MutationRequest(mutationId: makeId("edit"), workspaceId: binding.workspaceId, entityId: makeId("orphan"),
        action: "delete_session", expectedRevision: 1)
    let queued = try await repo.stage(edit, entryId: makeId("queued"), createdAt: makeInstant())

    // A malformed complete snapshot must roll back instead of silently pruning the orphan.
    await #expect(throws: RepositoryError.missingReference) {
        try await repo.resetCoveredSnapshot(records: [survivor, orphan, retained], coverage: coverage,
            resumeCursor: "broken", acquiredAt: makeInstant())
    }
    #expect(try await repo.fetchSyncState().cursor == "full")

    if incremental {
        try await repo.resetCoveredSnapshot(records: [orphanParent, survivor], coverage: [.task],
            resumeCursor: "task-only", acquiredAt: makeInstant())
        let tombstone = DomainRecord.task(TaskRecord(metadata: metadata("parent", deleted: true), content: TaskContent(title: "Parent")))
        try await repo.applyChangesPage(records: [tombstone], cursor: "after", acquiredAt: makeInstant())
    } else {
        try await repo.resetCoveredSnapshot(records: [survivor], coverage: [.task],
            resumeCursor: "after", acquiredAt: makeInstant())
    }

    try await repo.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let saved = try await reopened.snapshot()
    #expect(try await reopened.fetchSyncState().cursor == "after")
    #expect(saved.entity(makeId("orphan")) == nil)
    #expect(saved.entity(makeId("retained"))?.confirmed == retained)
    let conflict = try #require(saved.outbox.first)
    #expect(conflict.state == .conflict)
    #expect(conflict.requestBytes == queued.requestBytes)
    try await reopened.resolveConflict(entryId: conflict.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(try await reopened.snapshot().outbox.isEmpty)
}


@Test(arguments: ["create_project", "create_task", "create_session"], ["restart", "disconnect", "malformed"])
func observedInterruptedCreateStillReplaysOriginalReceipt(action: String, interruption: String) async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding()
    let url = root.appendingPathComponent("interrupted.sqlite")
    let initial = try SQLiteRepository(databaseURL: url, binding: binding)
    let parent = makeId("session-parent")
    let metadata = RecordMetadata(id: parent, workspaceId: binding.workspaceId,
        revision: 1, createdAt: makeInstant(), updatedAt: makeInstant())
    try await initial.cacheConfirmed([.task(TaskRecord(metadata: metadata, content: TaskContent(title: "Parent")))])
    let data: JSONObject
    if action == "create_session" {
        let timing = SessionTiming.resolved(startAt: makeInstant(), endAt: makeInstant("2026-11-10T13:00:00Z"), timeZoneId: "UTC")
        data = SessionContent(taskId: parent, timing: timing).json
    } else {
        data = ["title": .string("New record")]
    }
    let request = try MutationRequest(mutationId: makeId("interrupted"), workspaceId: binding.workspaceId,
        entityId: makeId("created"), action: action, expectedRevision: 0, data: data)
    let original = try await initial.stage(request, entryId: makeId("entry"), createdAt: makeInstant())
    let transport = MockSyncTransport()
    let committed = try await MockSyncTransport().pushMutation(original.requestBytes, bearerToken: "fixture").get()
    let first = SyncEngine(repository: initial, transport: transport,
        tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    switch interruption {
    case "restart":
        try await initial.transition(original.clientEntryId, to: .inFlight, error: nil)
    case "disconnect":
        transport.pushResponses[request.mutationId] = .failure(.networkUnavailable("Response lost"))
        #expect(try await first.drainOutbox().pushedCount == 0)
    default:
        let malformed = SyncError.invalidPayload("Malformed acknowledgment")
        transport.pushResponses[request.mutationId] = .failure(malformed)
        await #expect(throws: malformed) { try await first.drainOutbox() }
    }
    let wire = try #require(committed.confirmedRecord)
    let record = try DomainRecord(json: wire)
    try await initial.close()
    let recovered = try SQLiteRepository(databaseURL: url, binding: binding)
    try await recovered.cacheConfirmed([record])

    let pending = try #require(try await recovered.snapshot().outbox.first)
    #expect(pending.state == .pending)
    #expect(pending.requestBytes == original.requestBytes)
    #expect(pending.attempts == 1)
    transport.pushResponses[request.mutationId] = .success(committed)
    let engine = SyncEngine(repository: recovered, transport: transport, tokenProvider: { "fixture" }, workspaceId: binding.workspaceId)
    #expect(try await engine.drainOutbox().pushedCount == 1)
    #expect(transport.pushedBytes == Array(repeating: original.requestBytes, count: interruption == "restart" ? 1 : 2))
    #expect(try await recovered.snapshot().outbox.isEmpty)
}

@Test func metadataUpdatesPreserveCoverageAndSuccessfulCursorAcrossConnections() async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let binding = syncBinding()
    let url = root.appendingPathComponent("cursor.sqlite")
    let writer = try SQLiteRepository(databaseURL: url, binding: binding)
    let reader = try SQLiteRepository(databaseURL: url, binding: binding)
    let acquired = makeInstant()
    let attempt = makeInstant("2026-11-10T13:00:00Z")
    let coverage: Set<EntityKind> = [.task, .project, .workSession]
    try await writer.resetCoveredSnapshot(records: [], coverage: coverage, resumeCursor: "first", acquiredAt: acquired)
    try await reader.recordSyncAttempt(at: attempt, success: false)
    #expect(try await writer.fetchSyncState() == SyncCursorState(cursor: "first", cursorAcquiredAt: acquired,
        lastAttemptedAt: attempt, lastSuccessfulAt: acquired))
    try await writer.saveSyncCursor("second", acquiredAt: attempt)
    #expect(try await reader.fetchSyncState() == SyncCursorState(cursor: "second", cursorAcquiredAt: attempt,
        lastAttemptedAt: attempt, lastSuccessfulAt: attempt))
    #expect(try await reader.snapshot().syncCoverage == coverage)
}
