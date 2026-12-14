import XCTest
import CryptoKit
import AuthenticationServices
import NextDomain
import NextStorage
@testable import Next

@MainActor final class RepositoryWorkspaceTests: XCTestCase {
    func testOrdinarySessionActionsAllowTwoPendingSessionsAndKeepDeadline() async throws {
        let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        let records = try SyntheticWorkspaceSeed.records()
        try await repo.resetCoveredSnapshot(records: records, coverage: [.task, .project, .workSession], resumeCursor: "mixed", acquiredAt: Instant("2026-11-15T12:00:00Z"))
        let model = RepositoryWorkspaceModel(repository: repo, accountWorkspace: true)
        await model.refresh()
        let taskId = try DomainID("synthetic:task:a")
        let start = try Instant("2027-01-15T15:00:00Z").date, end = try Instant("2027-01-15T16:00:00Z").date
        let due = model.snapshot?.taskProjections.first(where: { $0.id == taskId })?.content.due
        let first = await model.saveWorkSession(id: nil, taskId: taskId, start: start, end: end, timeZoneId: "America/New_York", reviewedRevision: nil)
        XCTAssertTrue(first, model.errorMessage ?? "")
        let second = await model.saveWorkSession(id: nil, taskId: taskId, start: start.addingTimeInterval(7200), end: end.addingTimeInterval(7200), timeZoneId: "America/New_York", reviewedRevision: nil)
        XCTAssertTrue(second, model.errorMessage ?? "")
        XCTAssertEqual(model.snapshot?.outbox.count, 2)
        XCTAssertEqual(model.snapshot?.taskProjections.first(where: { $0.id == taskId })?.content.due, due)
        XCTAssertEqual(model.snapshot?.outbox.map { $0.request.action }, [.createSession, .createSession])
    }

    func testInterruptedAppleSignInRequiresFreshMatchingCallback() throws {
        let provider = ASAuthorizationAppleIDProvider()
        var challenge = AppleSignInChallenge()
        let interrupted = provider.createRequest()
        challenge.prepare(interrupted)
        var relaunched = AppleSignInChallenge()
        XCTAssertNil(relaunched.consume(state: interrupted.state))
        let current = provider.createRequest()
        relaunched.prepare(current)
        XCTAssertNil(relaunched.consume(state: interrupted.state))
        let nonce = try XCTUnwrap(relaunched.consume(state: current.state))
        XCTAssertEqual(current.nonce, SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined())
        XCTAssertNil(relaunched.consume(state: current.state))
    }

    func testOrdinaryStartupRetriesSharedStorageFailure() async throws {
        let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        var attempts = 0
        let session = AppRepositoryWorkspaceSession {
            attempts += 1
            guard attempts > 1 else { throw SharedStorageError.unavailable }
            return repo
        }
        await session.start()
        XCTAssertNil(session.model)
        XCTAssertNotNil(session.failure)
        await session.start()
        XCTAssertNotNil(session.model)
        XCTAssertNil(session.failure)
        await session.start()
        XCTAssertEqual(attempts, 2)
    }

    func testLegacyDemoBindingCannotAutomaticallyOpenAnAccount() throws {
        let suite = "Next.Test.Binding." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ActiveBindingStore(defaults: defaults)
        defaults.set(ActiveBindingStore.fallbackBinding.subject.uuidString, forKey: "Next.activeWorkspaceBinding.subject")
        defaults.set("workspace-demo", forKey: "Next.activeWorkspaceBinding.workspaceId")
        XCTAssertThrowsError(try store.activeBinding())
        XCTAssertThrowsError(try store.saveBinding(ActiveBindingStore.fallbackBinding))
        try store.saveBinding(SyntheticWorkspaceSeed.binding)
        XCTAssertEqual(try store.activeBinding(), SyntheticWorkspaceSeed.binding)
        store.clearBinding()
        XCTAssertThrowsError(try store.activeBinding())
    }

    func testMemoryAndSQLiteSupportedActionsAndProjections() async throws {
        for sqlite in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let repository: any TaskRepository = sqlite
                ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: SyntheticWorkspaceSeed.binding)
                : InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
            try await repository.cacheConfirmed(SyntheticWorkspaceSeed.records())
            let model = RepositoryWorkspaceModel(repository: repository)
            await model.refresh()
            XCTAssertEqual(model.tasks.map(\.id.rawValue), ["synthetic:task:a", "synthetic:task:b", "synthetic:task:c"])
            XCTAssertEqual(model.projectTitle(model.tasks[0].content.projectId), "Synthetic project")
            XCTAssertEqual(model.projectTitle(model.tasks[1].content.projectId), "Inbox")
            XCTAssertEqual(model.snapshot?.scheduleProjection.deadlines.count, 2)
            XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 2)
            guard case .legacyLocalUnresolved = model.snapshot?.scheduleProjection.sessions.last?.timing else {
                return XCTFail("Unresolved local time must remain explicit")
            }
            let a = try DomainID("synthetic:task:a"), b = try DomainID("synthetic:task:b"), c = try DomainID("synthetic:task:c")
            let edited = await model.edit(a, title: "Local café 🧭", description: "Draft\nretained")
            XCTAssertTrue(edited)
            XCTAssertEqual(model.tasks[0].content.title, "Local café 🧭")
            XCTAssertEqual(model.tasks[0].confirmedRevision, 1)
            let bytes = try XCTUnwrap(model.snapshot?.outbox.first?.requestBytes)
            let duplicate = await model.edit(a, title: "Must not overwrite", description: "")
            XCTAssertFalse(duplicate)
            XCTAssertEqual(model.snapshot?.outbox.first?.requestBytes, bytes)
            XCTAssertNotNil(model.blockReason(model.tasks[0]))
            let completed = await model.toggle(b), reopened = await model.toggle(c)
            XCTAssertTrue(completed); XCTAssertTrue(reopened)
            XCTAssertEqual(model.tasks.first { $0.id == b }?.content.status, .completed)
            XCTAssertEqual(model.tasks.first { $0.id == c }?.content.status, .open)
            XCTAssertNil(model.tasks.first { $0.id == b }?.content.completedAt, "Do not manufacture server completion timestamp")
            let inbox = await model.add(title: "New Inbox", description: "Text", projectID: nil)
            let project = await model.add(title: "New project task", description: "", projectID: try DomainID("synthetic:project"))
            XCTAssertTrue(inbox); XCTAssertTrue(project)
            XCTAssertEqual(model.tasks.first { $0.content.title == "New Inbox" }?.content.projectId, nil)
            XCTAssertEqual(model.tasks.first { $0.content.title == "New project task" }?.content.projectId?.rawValue, "synthetic:project")
            await model.ingestSyntheticConflict()
            XCTAssertEqual(model.snapshot?.pendingState(for: a), .conflict)
            XCTAssertEqual(model.tasks.first { $0.id == a }?.content.title, "Local café 🧭")
            XCTAssertEqual(model.tasks.first { $0.id == a }?.confirmedRevision, 2)
            XCTAssertEqual(model.snapshot?.outbox.first?.requestBytes, bytes)
            if let repository = repository as? SQLiteRepository { try await repository.close() }
        }
    }

    func testCommittedCreateWithFailedRefreshCannotCreateDuplicateOnRetry() async throws {
        let base = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await base.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let failing = FailingPostCommitReadRepository(base: base)
        let model = RepositoryWorkspaceModel(repository: failing); await model.refresh()
        let saved = await model.add(title: "Committed once", description: "", projectID: nil)
        XCTAssertTrue(saved, "Save succeeded durably even when publication failed")
        XCTAssertTrue(model.requiresReload)
        let retry = await model.add(title: "Committed once", description: "", projectID: nil)
        XCTAssertFalse(retry)
        let durable = await base.snapshot()
        XCTAssertEqual(durable.outbox.count, 1)
        XCTAssertEqual(durable.taskProjections.filter { $0.content.title == "Committed once" }.count, 1)
        await model.refresh()
        XCTAssertFalse(model.requiresReload)
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
    }

    func testSharedSyntheticSessionAppliesResetOnceBeforeOpening() async throws {
        let config = SyntheticWorkspaceConfiguration(runID: "session-" + UUID().uuidString, reset: true)
        let session = SyntheticWorkspaceSession()
        await session.open(config)
        XCTAssertNil(session.failure)
        let first = try XCTUnwrap(session.model)
        _ = await first.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Shared durable draft", description: "")
        let before = first.snapshot
        await session.open(config)
        XCTAssertTrue(first === session.model)
        let after = try await first.repository.snapshot()
        XCTAssertEqual(after, before)
        if let sqlite = first.repository as? SQLiteRepository { try await sqlite.close() }
        let root = try SyntheticWorkspaceConfiguration(runID: config.runID, reset: false).prepareRunRoot()
        try FileManager.default.removeItem(at: root)
    }

    func testFailedStageDoesNotPublishOptimisticDraft() async throws {
        let base = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await base.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let model = RepositoryWorkspaceModel(repository: FailingStageRepository(base: base))
        await model.refresh()
        let before = model.snapshot
        let saved = await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Lost", description: "")
        XCTAssertFalse(saved); XCTAssertEqual(model.snapshot, before)
        XCTAssertNotNil(model.errorMessage); XCTAssertFalse(model.isBusy)
    }

    func testCommandsAndRefreshCannotRaceSuspendedStage() async throws {
        let base = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await base.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let gate = GatedStageRepository(base: base)
        let model = RepositoryWorkspaceModel(repository: gate)
        await model.refresh()
        let first = Task { await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Durable only", description: "") }
        while !(await gate.hasStarted) { await Task.yield() }
        XCTAssertEqual(model.tasks[0].content.title, "Synthetic plan", "Do not publish before durable stage")
        let second = await model.toggle(SyntheticWorkspaceSeed.conflictTaskID)
        XCTAssertFalse(second)
        await model.refresh()
        await gate.resume()
        let saved = await first.value
        XCTAssertTrue(saved); XCTAssertEqual(model.tasks[0].content.title, "Durable only")
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
    }

    func testPermissionRetryPreservesIdentityAndRejectsStaleReview() async throws {
        let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await repo.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        _ = await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Local title", description: "")
        let item = try XCTUnwrap(model.snapshot?.outbox.first)
        try await repo.transition(item.clientEntryId, to: .permissionRequired, error: nil)
        await model.refresh()
        let denied = try XCTUnwrap(model.snapshot?.outbox.first)
        await model.retryAfterPermission(denied)
        XCTAssertEqual(model.snapshot?.outbox.first?.state, .pending)
        XCTAssertEqual(model.snapshot?.outbox.first?.requestBytes, item.requestBytes)
        await model.ingestSyntheticConflict()
        await model.retryAfterPermission(denied)
        XCTAssertEqual(model.snapshot?.outbox.first?.state, .conflict)
        XCTAssertEqual(model.snapshot?.outbox.first?.requestBytes, item.requestBytes)
        XCTAssertNotNil(model.errorMessage)
    }

    func testAllOutboxStatesArePreservedAndBlockEdits() async throws {
        for state in [OutboxState.pending, .inFlight, .conflict, .permissionRequired] {
            let repository = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
            try await repository.cacheConfirmed(SyntheticWorkspaceSeed.records())
            let model = RepositoryWorkspaceModel(repository: repository)
            await model.refresh()
            _ = await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Draft", description: "")
            let item = try XCTUnwrap(model.snapshot?.outbox.first)
            if state != .pending { try await repository.transition(item.clientEntryId, to: state, error: .object(["code": .string("synthetic_test")])) }
            await model.refresh()
            XCTAssertEqual(model.snapshot?.outbox.first?.state, state)
            let reason = model.blockReason(model.tasks[0]) ?? ""
            XCTAssertTrue(reason.contains("draft"))
            switch state { case .pending: XCTAssertTrue(reason.contains("synchronization")); case .inFlight: XCTAssertTrue(reason.contains("Sending")); case .conflict: XCTAssertTrue(reason.contains("conflict")); case .permissionRequired: XCTAssertTrue(reason.contains("permission")) }
            let saved = await model.toggle(SyntheticWorkspaceSeed.conflictTaskID)
            XCTAssertFalse(saved)
        }
    }

    func testSQLiteSeedConflictAndExactBytesSurviveReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("cache.sqlite")
        let repository = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        try await repository.seedIfEmpty(SyntheticWorkspaceSeed.records())
        let model = RepositoryWorkspaceModel(repository: repository); await model.refresh()
        _ = await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Restart draft", description: "Exact bytes")
        let before = try await repository.snapshot()
        try await repository.seedIfEmpty(SyntheticWorkspaceSeed.records())
        let seeded = try await repository.snapshot(); XCTAssertEqual(seeded, before)
        await model.ingestSyntheticConflict()
        let conflict = try await repository.snapshot()
        try await repository.close()
        let reopened = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        try await reopened.seedIfEmpty(SyntheticWorkspaceSeed.records())
        let after = try await reopened.snapshot()
        XCTAssertEqual(after, conflict)
        XCTAssertEqual(after.outbox.first?.requestBytes, before.outbox.first?.requestBytes)
        XCTAssertEqual(after.pendingState(for: SyntheticWorkspaceSeed.conflictTaskID), .conflict)
        try await reopened.close()
    }

    func testAtomicConcurrentSeedDoesNotReplaceWinnerOrPendingDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("cache.sqlite")
        let a = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        let b = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        let records = try SyntheticWorkspaceSeed.records()
        async let first: Void = a.seedIfEmpty(records)
        async let second: Void = b.seedIfEmpty(records)
        _ = try await (first, second)
        let initial = try await a.snapshot(); XCTAssertEqual(initial.entities.count, 6)
        let model = RepositoryWorkspaceModel(repository: a); await model.refresh()
        _ = await model.edit(SyntheticWorkspaceSeed.conflictTaskID, title: "Race winner draft", description: "")
        let before = try await a.snapshot()
        try await b.seedIfEmpty(records)
        let after = try await a.snapshot(); XCTAssertEqual(after, before)
        try await a.close(); try await b.close()
    }
}

private actor FailingStageRepository: TaskRepository, RepositoryTestForwarding {
    var underlying: any TaskRepository { base }
    let base: InMemoryRepository
    init(base: InMemoryRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot { await base.snapshot() }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem { throw CocoaError(.fileWriteOutOfSpace) }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
}
private actor GatedStageRepository: TaskRepository, RepositoryTestForwarding {
    var underlying: any TaskRepository { base }
    let base: InMemoryRepository
    var hasStarted = false
    var continuation: CheckedContinuation<Void, Never>?
    init(base: InMemoryRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot { await base.snapshot() }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        await withCheckedContinuation { continuation = $0; hasStarted = true }
        return try await base.stage(request, entryId: entryId, createdAt: createdAt)
    }
    func resume() { continuation?.resume(); continuation = nil }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
}

private actor FailingPostCommitReadRepository: TaskRepository, RepositoryTestForwarding {
    var underlying: any TaskRepository { base }
    let base: InMemoryRepository
    var failNextRead = false
    init(base: InMemoryRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot {
        if failNextRead { failNextRead = false; throw CocoaError(.fileReadUnknown) }
        return await base.snapshot()
    }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        let item = try await base.stage(request, entryId: entryId, createdAt: createdAt)
        failNextRead = true; return item
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
}

protocol RepositoryTestForwarding: Actor, TaskRepository {
    var underlying: any TaskRepository { get }
}

extension RepositoryTestForwarding {
    func fetchSyncState() async throws -> SyncCursorState { try await underlying.fetchSyncState() }
    func saveSyncCursor(_ cursor: String, acquiredAt: Instant) async throws { try await underlying.saveSyncCursor(cursor, acquiredAt: acquiredAt) }
    func recordSyncAttempt(at: Instant, success: Bool) async throws { try await underlying.recordSyncAttempt(at: at, success: success) }
    func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) async throws {
        try await underlying.acknowledgeOutboxReceipt(entryId: entryId, receipt: receipt, confirmedRecord: confirmedRecord)
    }
    func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) async throws {
        try await underlying.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt)
    }
    func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        return try await underlying.createSession(taskId: taskId, timing: timing, sessionId: sessionId, entryId: entryId, createdAt: createdAt)
    }
    func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        return try await underlying.updateSession(sessionId: sessionId, timing: timing, entryId: entryId, createdAt: createdAt)
    }
    func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        return try await underlying.deleteSession(sessionId: sessionId, entryId: entryId, createdAt: createdAt)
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
        return try await underlying.completeRecurringTask(
            taskId: taskId,
            completedAt: completedAt,
            nextTaskId: nextTaskId,
            ruleParameters: ruleParameters,
            completeEntryId: completeEntryId,
            createEntryId: createEntryId,
            createdAt: createdAt
        )
    }
    func fetchProposals(status: ProposalStatus?) async throws -> [ProposalRecord] {
        try await underlying.fetchProposals(status: status)
    }
    func recordProposal(_ proposal: ProposalRecord) async throws {
        try await underlying.recordProposal(proposal)
    }
    func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) async throws -> MutationReceipt {
        return try await underlying.decideProposal(id: id, decision: decision, mutationId: mutationId)
    }
    func fetchConnectionSummaries() async throws -> [ConnectionSummary] {
        try await underlying.fetchConnectionSummaries()
    }
    func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) async throws {
        try await underlying.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
    }
    func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        return try await underlying.resolveDeadlineConflict(taskId: taskId, chosenDeadline: chosenDeadline, expectedRevision: expectedRevision, mutationId: mutationId, entryId: entryId, createdAt: createdAt)
    }
}
