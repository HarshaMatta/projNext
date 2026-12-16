import Foundation
import Testing
@testable import NextDomain
@testable import NextStorage

@Suite("Reconciliation and User Correction Tests")
struct ReconciliationTests {
    private let workspaceBinding = WorkspaceBinding(
        subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        workspaceId: try! DomainID("workspace:recon-test")
    )

    private func makeTask(
        id: String,
        title: String,
        due: DueValue? = nil,
        priority: Priority? = nil,
        revision: Int64 = 1
    ) throws -> TaskRecord {
        let taskId = try DomainID(id)
        let now = try Instant("2026-11-10T12:00:00Z")
        return TaskRecord(
            metadata: RecordMetadata(
                id: taskId,
                workspaceId: workspaceBinding.workspaceId,
                revision: revision,
                createdAt: now,
                updatedAt: now
            ),
            content: TaskContent(
                title: title,
                descriptionMarkdown: "",
                sortKey: "a0",
                status: .open,
                due: due,
                priority: priority
            ),
            fieldStates: []
        )
    }

    @Test func accountRepositoryRefusesSyntheticOwnerDecisions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = AccountStorageManager(rootDirectory: root)
        let repository = try await manager.repository(for: workspaceBinding)
        let original = try DateOnly("2026-11-15")
        let task = try makeTask(id: "account-task", title: "Review contract", due: .date(original))
        try await repository.cacheConfirmed([.task(task)])
        let before = try await repository.snapshot()
        let failure = RepositoryError.unsupportedOperation("Account decisions require server confirmation.")
        await #expect(throws: failure) {
            try await repository.decideProposal(id: DomainID("proposal"), decision: .accept, mutationId: DomainID("decision"))
        }
        await #expect(throws: failure) {
            try await repository.resolveDeadlineConflict(taskId: task.metadata.id, chosenDeadline: nil,
                expectedRevision: 1, mutationId: DomainID("edit"), entryId: DomainID("entry"), createdAt: task.metadata.createdAt)
        }
        #expect(try await repository.snapshot() == before)
        try await manager.closeAll()
    }

    @Test("AC1: Conflicting deadlines remain visible for resolution")
    func conflictingDeadlinesRemainVisibleForResolution() async throws {
        let repo = InMemoryRepository(binding: workspaceBinding)
        let taskDeadline = DueValue.date(try DateOnly("2026-11-15"))
        let task = try makeTask(id: "task:deadline-conflict", title: "Review Contract", due: taskDeadline)
        try await repo.cacheConfirmed([.task(task)])

        let proposedDeadline = DueValue.instant(try Instant("2026-11-18T17:00:00Z"))
        let proposalId = try DomainID("prop:deadline-001")
        let planId = try DomainID("plan:deadline-001")
        let now = try Instant("2026-11-10T12:05:00Z")

        let proposal = ProposalRecord(
            id: proposalId,
            workspaceId: workspaceBinding.workspaceId,
            revision: 1,
            planId: planId,
            payloadSha256: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
            targetEntityIds: [task.metadata.id],
            sourceConnectionId: try DomainID("conn:chatgpt"),
            sourceTitle: "ChatGPT Custom Actions",
            status: .pending,
            reviewReasons: [.protectedField],
            diffs: [
                ProposalFieldDiff(
                    field: .due,
                    currentValue: .object(taskDeadline.json),
                    proposedValue: .object(proposedDeadline.json)
                )
            ],
            createdAt: now
        )
        await repo.recordProposal(proposal)

        // 1. Detect conflict: both current and proposed deadlines must be visible
        let snapshot = await repo.snapshot()
        let conflicts = ReconciliationEngine.detectDeadlineConflicts(
            tasks: [task],
            proposals: snapshot.proposals
        )
        #expect(conflicts.count == 1)
        let conflict = conflicts[0]
        #expect(conflict.taskId == task.metadata.id)
        #expect(conflict.currentDeadline == taskDeadline)
        #expect(conflict.proposedDeadline == proposedDeadline)
        #expect(conflict.sourceTitle == "ChatGPT Custom Actions")

        // 2. Resolve conflict by accepting proposed deadline
        let resolveEntryId = try DomainID("entry:resolve-001")
        let resolveMutId = try DomainID("mut:resolve-001")
        let outboxItem = try await repo.resolveDeadlineConflict(
            taskId: task.metadata.id,
            chosenDeadline: proposedDeadline,
            expectedRevision: 1,
            mutationId: resolveMutId,
            entryId: resolveEntryId,
            createdAt: now
        )
        #expect(outboxItem.request.action == .updateTask)
        #expect(outboxItem.request.data?["due"] == .object(proposedDeadline.json))

        // 3. Verify proposal is marked resolved/accepted
        let updatedProposals = await repo.fetchProposals(status: .accepted)
        #expect(updatedProposals.count == 1)
        #expect(updatedProposals[0].id == proposalId)
    }

    @Test("AC2: Undo preserves newer changes and checks versions")
    func undoPreservesNewerChanges() async throws {
        let repo = InMemoryRepository(binding: workspaceBinding)
        let task = try makeTask(id: "task:undo-test", title: "Original Title", priority: .p1, revision: 1)
        try await repo.cacheConfirmed([.task(task)])

        // Change 1: Assistant updates priority to P2 (revision moves to 2)
        let now2 = try Instant("2026-11-10T12:02:00Z")
        let taskRev2 = TaskRecord(
            metadata: RecordMetadata(
                id: task.metadata.id,
                workspaceId: workspaceBinding.workspaceId,
                revision: 2,
                createdAt: task.metadata.createdAt,
                updatedAt: now2
            ),
            content: TaskContent(
                title: "Original Title",
                descriptionMarkdown: "",
                sortKey: "a0",
                status: .open,
                priority: .p2
            ),
            fieldStates: [FieldState(field: .priority, lastWriterKind: .assistant, isProtected: false)]
        )
        try await repo.cacheConfirmed([.task(taskRev2)])

        // Change 2: Owner updates title to "New Title" (revision moves to 3)
        let now3 = try Instant("2026-11-10T12:04:00Z")
        let taskRev3 = TaskRecord(
            metadata: RecordMetadata(
                id: task.metadata.id,
                workspaceId: workspaceBinding.workspaceId,
                revision: 3,
                createdAt: task.metadata.createdAt,
                updatedAt: now3
            ),
            content: TaskContent(
                title: "New Title",
                descriptionMarkdown: "",
                sortKey: "a0",
                status: .open,
                priority: .p2
            ),
            fieldStates: [
                FieldState(field: .priority, lastWriterKind: .assistant, isProtected: false),
                FieldState(field: .title, lastWriterKind: .owner, isProtected: true)
            ]
        )
        try await repo.cacheConfirmed([.task(taskRev3)])

        // 1. Stale undo attempt: attempting to revert priority using stale revision 2 must throw revisionConflict
        #expect(throws: RepositoryError.revisionConflict) {
            try ReconciliationEngine.generateSelectiveUndoPatch(
                task: taskRev3,
                workspaceId: workspaceBinding.workspaceId,
                field: .priority,
                previousValue: .string(Priority.p1.rawValue),
                expectedRevision: 2,
                mutationId: try DomainID("mut:undo-stale")
            )
        }

        // 2. Fresh undo attempt at current revision 3: reverts priority to P1 while preserving title
        let validUndoRequest = try ReconciliationEngine.generateSelectiveUndoPatch(
            task: taskRev3,
            workspaceId: workspaceBinding.workspaceId,
            field: .priority,
            previousValue: .string(Priority.p1.rawValue),
            expectedRevision: 3,
            mutationId: try DomainID("mut:undo-valid")
        )
        #expect(validUndoRequest.expectedRevision == 3)
        #expect(validUndoRequest.data?["priority"] == .string("P1"))
        #expect(validUndoRequest.data?["title"] == nil) // Title is preserved untouched!
    }

    @Test("AC3: User sees source and last successful sync with dual timestamps")
    func userSeesSourceAndLastSuccessfulSync() async throws {
        let repo = InMemoryRepository(binding: workspaceBinding)

        // 1. Initial attempt: run attempted at 10:00 but failed (lastSuccessfulAt remains nil)
        let now = Date()
        let clock = ISO8601DateFormatter()
        let attempt1 = try Instant(clock.string(from: now.addingTimeInterval(-900)))
        await repo.recordSyncAttempt(at: attempt1, success: false)

        var connections = await repo.fetchConnectionSummaries()
        let chatgpt = connections.first { $0.provider == "chatgpt" }
        #expect(chatgpt != nil)
        #expect(chatgpt?.lastAttemptedAt == attempt1)
        #expect(chatgpt?.lastSuccessfulAt == nil)
        #expect(chatgpt?.healthStatus == "degraded")

        // 2. Successful attempt: run succeeded at 10:15
        let attempt2 = try Instant(clock.string(from: now))
        await repo.recordSyncAttempt(at: attempt2, success: true)

        connections = await repo.fetchConnectionSummaries()
        let chatgptSuccess = connections.first { $0.provider == "chatgpt" }
        #expect(chatgptSuccess?.lastAttemptedAt == attempt2)
        #expect(chatgptSuccess?.lastSuccessfulAt == attempt2)
        #expect(chatgptSuccess?.healthStatus == "healthy")

        // 3. Stale detection: after 25 hours without success, status is stale
        let future = try Instant(clock.string(from: now.addingTimeInterval(25 * 3600)))
        let staleHealth = ReconciliationEngine.evaluateConnectionHealth(
            lastAttemptedAt: attempt2,
            lastSuccessfulAt: attempt2,
            now: future
        )
        #expect(staleHealth == "stale")
    }

    @Test("AC4: Deletion and completion never inferred from omission")
    func deletionAndCompletionNeverInferredFromOmission() throws {
        let task1 = try makeTask(id: "task:retain-1", title: "Important Task 1")
        let task2 = try makeTask(id: "task:retain-2", title: "Important Task 2")
        let allTasks = [task1, task2]

        // External summary only returned task1 (task2 is omitted)
        let externalSummaryIds: Set<DomainID> = [task1.metadata.id]

        // Verify zero deletions/completions inferred
        let deletions = ReconciliationEngine.enforceNoOmissionInference(
            tasks: allTasks,
            summaryTaskIds: externalSummaryIds
        )
        #expect(deletions.isEmpty)
    }

    @Test("Per-connection auto-add preference toggling and persistence")
    func perConnectionAutoAddPreference() async throws {
        let repo = InMemoryRepository(binding: workspaceBinding)
        let museId = try DomainID("conn:muse")

        // Initial default: muse autoAdd is false
        var connections = await repo.fetchConnectionSummaries()
        var muse = connections.first { $0.connectionId == museId }
        #expect(muse?.autoAddPreference == false)

        // Toggle autoAdd on
        await repo.updateConnectionAutoAddPreference(connectionId: museId, autoAdd: true)

        connections = await repo.fetchConnectionSummaries()
        muse = connections.first { $0.connectionId == museId }
        #expect(muse?.autoAddPreference == true)
    }

    @Test("SQLite reconciliation persistence and reopen parity")
    func sqliteReconciliationPersistenceAndParity() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("nx043-recon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("recon.sqlite")
        let repo = try SQLiteRepository(databaseURL: dbURL, binding: workspaceBinding)

        let taskDeadline = DueValue.date(try DateOnly("2026-11-20"))
        let task = try makeTask(id: "task:sqlite-recon", title: "SQLite Task", due: taskDeadline)
        try await repo.cacheConfirmed([.task(task)])

        let proposedDeadline = DueValue.instant(try Instant("2026-11-22T09:00:00Z"))
        let propId = try DomainID("prop:sqlite-001")
        let planId = try DomainID("plan:sqlite-001")
        let now = try Instant("2026-11-10T12:00:00Z")

        let proposal = ProposalRecord(
            id: propId,
            workspaceId: workspaceBinding.workspaceId,
            revision: 1,
            planId: planId,
            payloadSha256: "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899",
            targetEntityIds: [task.metadata.id],
            sourceConnectionId: try DomainID("conn:muse"),
            sourceTitle: "Meta Muse Tracker",
            status: .pending,
            reviewReasons: [.protectedField],
            diffs: [
                ProposalFieldDiff(
                    field: .due,
                    currentValue: .object(taskDeadline.json),
                    proposedValue: .object(proposedDeadline.json)
                )
            ],
            createdAt: now
        )
        try await repo.recordProposal(proposal)
        try await repo.updateConnectionAutoAddPreference(connectionId: try DomainID("conn:muse"), autoAdd: true)

        // Verify loaded via SQLite
        let proposals = try await repo.fetchProposals(status: .pending)
        #expect(proposals.count == 1)
        #expect(proposals[0].id == propId)

        // Resolve conflict in SQLite
        let resolveEntryId = try DomainID("entry:sqlite-resolve")
        let resolveMutId = try DomainID("mut:sqlite-resolve")
        _ = try await repo.resolveDeadlineConflict(
            taskId: task.metadata.id,
            chosenDeadline: proposedDeadline,
            expectedRevision: 1,
            mutationId: resolveMutId,
            entryId: resolveEntryId,
            createdAt: now
        )

        // Reopen database and verify persisted state
        let reopened = try SQLiteRepository(databaseURL: dbURL, binding: workspaceBinding)
        let reopenedProposals = try await reopened.fetchProposals(status: .accepted)
        #expect(reopenedProposals.count == 1)
        #expect(reopenedProposals[0].id == propId)

        let reopenedConnections = try await reopened.fetchConnectionSummaries()
        let muse = reopenedConnections.first { $0.connectionId.rawValue == "conn:muse" }
        #expect(muse?.autoAddPreference == true)
    }
}
