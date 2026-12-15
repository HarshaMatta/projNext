import AppIntents
import XCTest
import NextCore
import NextDomain
import NextStorage
@testable import Next

@MainActor final class AccountIntentTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var bindings: ActiveBindingStore!
    private var manager: AccountStorageManager!
    private var provider: AppGroupRepositoryProvider!
    private var binding: WorkspaceBinding!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = "Next.Test.AccountIntents." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        bindings = ActiveBindingStore(defaults: defaults)
        binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("intent-account-a"))
        try bindings.saveBinding(binding)
        manager = AccountStorageManager(rootDirectory: root)
        provider = AppGroupRepositoryProvider(storageManager: manager, bindingStore: bindings)
    }

    override func tearDown() async throws {
        try await manager.closeAll()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func task(_ id: String, project: DomainID? = nil, recurrence: RecurrenceMembership? = nil,
                      status: TaskStatus = .open) throws -> DomainRecord {
        let now = try Instant("2026-11-15T12:00:00Z")
        return .task(TaskRecord(metadata: RecordMetadata(id: try DomainID(id), workspaceId: binding.workspaceId,
            revision: 1, createdAt: now, updatedAt: now),
            content: TaskContent(title: id, sortKey: "a", projectId: project, status: status,
                                 completedAt: status == .completed ? now : nil, recurrence: recurrence)))
    }

    func testCaptureReportsPendingAndRejectsUnsupportedInputsBeforeStaging() async throws {
        let repo = try await provider.repository()
        for unsupported in ["project", "time"] {
            let intent = CreateTaskIntent(repositoryProvider: provider)
            intent.title = "Must not stage"
            if unsupported == "project" { intent.projectTitle = "Work" }
            if unsupported == "time" { intent.scheduledTimeWindow = "10:00-11:00" }
            do { _ = try await intent.perform(); XCTFail("Unsupported input staged") }
            catch let error as TaskIntentError {
                guard case .validationFailed = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
        let before = try await repo.snapshot()
        XCTAssertTrue(before.outbox.isEmpty)
        let capture = CreateTaskIntent(repositoryProvider: provider)
        capture.title = "Offline capture"
        let result = try await capture.perform()
        let entity = try XCTUnwrap(result.value)
        XCTAssertEqual(entity.synchronizationStatus, "pending")
        XCTAssertTrue(entity.displayRepresentation.subtitle != nil)
        let after = try await repo.snapshot()
        XCTAssertEqual(after.outbox.count, 1)
        XCTAssertEqual(after.outbox.first?.request.data?["due"], .null)
        XCTAssertEqual(after.taskProjections.first?.pendingState, .pending)
    }

    func testSchedulingInputsPersistAsResolvedSessionAndAmbiguousProjectsFailBeforeCapture() async throws {
        let repo = try await provider.repository()
        let canonical = try XCTUnwrap(repo as? SQLiteRepository)
        let now = try Instant("2026-11-15T12:00:00Z")
        func project(_ id: String) throws -> DomainRecord {
            .project(ProjectRecord(metadata: RecordMetadata(id: try DomainID(id), workspaceId: binding.workspaceId,
                revision: 1, createdAt: now, updatedAt: now), content: ProjectContent(title: "Work")))
        }
        try await canonical.resetCoveredSnapshot(records: [project("work")], coverage: [.task, .project, .workSession], resumeCursor: "mixed", acquiredAt: now)
        let intent = CreateTaskIntent(repositoryProvider: provider)
        intent.title = "Scheduled capture"; intent.projectTitle = "Work"
        intent.scheduledDate = "2027-01-15"; intent.scheduledTimeWindow = "10:00-11:00"; intent.scheduledTimeZone = "America/New_York"
        _ = try await intent.perform()
        let before = try await repo.snapshot()
        XCTAssertEqual(before.outbox.map { $0.request.action }, [.createTask, .createSession])
        XCTAssertEqual(before.taskProjections.first?.content.projectId, try DomainID("work"))
        XCTAssertNil(before.taskProjections.first?.content.due)
        XCTAssertEqual(before.outbox.last?.request.data?["timing"], .object(["kind": .string("resolved"),
            "startAt": .string("2027-01-15T15:00:00Z"), "endAt": .string("2027-01-15T16:00:00Z"), "timeZoneId": .string("America/New_York")]))
        try await manager.closeAll()
        let reopened = try await provider.repository()
        let after = try await reopened.snapshot()
        XCTAssertEqual(after.outbox, before.outbox)
        try await reopened.cacheConfirmed([project("same-name")])
        let ambiguous = CreateTaskIntent(repositoryProvider: provider)
        ambiguous.title = "Ambiguous"; ambiguous.projectTitle = "work"
        do { _ = try await ambiguous.perform(); XCTFail("Ambiguous project must fail") } catch is TaskIntentError {}
        let final = try await reopened.snapshot()
        XCTAssertEqual(final.outbox, before.outbox)
        XCTAssertThrowsError(try CreateTaskIntent.resolvedTiming(date: "2027-03-14", window: "02:15-03:15", zone: "America/New_York"))
    }

    func testCompletionAndReopenStayPendingUntilCanonicalAcknowledgment() async throws {
        let repo = try await provider.repository()
        try await repo.cacheConfirmed([task("open"), task("completed", status: .completed)])
        for (id, completed) in [("open", true), ("completed", false)] {
            let intent = SetTaskCompletionIntent(repositoryProvider: provider)
            intent.task = TaskEntity(id: id, title: id, project: "Inbox", status: "open", isCompleted: !completed)
            intent.isCompleted = completed
            let result = try await intent.perform()
            XCTAssertEqual(result.value?.synchronizationStatus, "pending")
            XCTAssertEqual(result.value?.isCompleted, completed)
            let retry = try await intent.perform()
            XCTAssertEqual(retry.value?.synchronizationStatus, "pending")
        }
        let snapshot = try await repo.snapshot()
        XCTAssertEqual(snapshot.outbox.count, 2, "Repeated requests must not enqueue duplicate writes")
    }

    func testBatchAndRecurringCompletionCannotBypassPilotBoundary() async throws {
        let repo = try await provider.repository()
        try await repo.cacheConfirmed([task("recurring", recurrence: .legacyUnlinked(
            frequency: .daily, anchor: .scheduled, timeZoneId: "UTC"))])
        let batch = BatchUpdateTasksIntent(repositoryProvider: provider)
        batch.updatesJSON = "[{\"action\":\"create\",\"title\":\"Forbidden\"}]"
        do { _ = try await batch.perform(); XCTFail("Batch write allowed") }
        catch is TaskIntentError {}
        let complete = SetTaskCompletionIntent(repositoryProvider: provider)
        complete.isCompleted = true
        do { _ = try await complete.perform(); XCTFail("Recurring completion allowed") }
        catch is TaskIntentError {}
        let after = try await repo.snapshot()
        XCTAssertTrue(after.outbox.isEmpty)
    }

    func testABAInvalidatesOldInvocationAndReopenedProviderUsesCurrentPartition() async throws {
        let old = try await IntentRepositorySession.open(provider)
        let aGeneration = bindings.generation
        let b = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("intent-account-b"))
        try bindings.saveBinding(b)
        let bRepo = try await provider.repository()
        try bindings.saveBinding(binding)
        XCTAssertNotEqual(aGeneration, bindings.generation)
        XCTAssertThrowsError(try old.validate())
        let restarted = AppGroupRepositoryProvider(storageManager: manager, bindingStore: bindings)
        let current = try await IntentRepositorySession.open(restarted)
        XCTAssertEqual(current.snapshot.binding, binding)
        try current.validate()
        let snapshotB = try await bRepo.snapshot()
        XCTAssertEqual(snapshotB.binding, b)
        XCTAssertTrue(snapshotB.outbox.isEmpty)
        bindings.clearBinding()
        XCTAssertThrowsError(try current.validate())
    }

    func testDelayedSnapshotFromPriorAccountCannotOpenOrReturnAResult() async throws {
        let base = try await provider.repository()
        let gate = AccountSnapshotGate(base: base)
        let delayed = BoundTestProvider(base: gate, bindings: bindings)
        let invocation = Task { try await IntentRepositorySession.open(delayed) }
        while !(await gate.started) { await Task.yield() }
        bindings.clearBinding()
        try bindings.saveBinding(WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("intent-account-b")))
        await gate.resume()
        do { _ = try await invocation.value; XCTFail("Old snapshot escaped its generation") }
        catch is AccountBindingError {}
        let snapshot = try await base.snapshot()
        XCTAssertTrue(snapshot.outbox.isEmpty)
    }

    func testDelayedWriteRemainsInOldPartitionAndCannotReportSuccessInNewAccount() async throws {
        let base = try await provider.repository()
        let gate = AccountStageGate(base: base)
        let delayed = BoundTestProvider(base: gate, bindings: bindings)
        let capture = CreateTaskIntent(repositoryProvider: delayed)
        capture.title = "Account A draft"
        let invocation = Task { try await capture.perform() }
        while !(await gate.started) { await Task.yield() }
        bindings.clearBinding()
        let b = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("intent-account-b"))
        try bindings.saveBinding(b)
        await gate.resume()
        do { _ = try await invocation.value; XCTFail("Retired account reported success") }
        catch is AccountBindingError {}
        let old = try await base.snapshot()
        XCTAssertEqual(old.outbox.count, 1, "Retain uncertain old-account work for reconciliation")
        let current = try await provider.repository().snapshot()
        XCTAssertEqual(current.binding, b)
        XCTAssertTrue(current.entities.isEmpty)
        XCTAssertTrue(current.outbox.isEmpty)
    }

    func testDelayedWidgetRefreshCannotReplaceSignedOutProjection() async throws {
        let base = try await provider.repository()
        try await base.cacheConfirmed([task("private-account-a-title")])
        let gate = AccountSnapshotGate(base: base)
        let store = WidgetSnapshotStore(fileURL: root.appendingPathComponent("projection.json"))
        let empty = WidgetSnapshot.empty
        try store.write(empty)
        let expectedScope = WidgetAccountScope(subject: binding.subject, workspaceId: binding.workspaceId.rawValue, generation: try XCTUnwrap(bindings.generation))
        let refresh = Task { await AppWidgetSnapshotCoordinator.refreshWidgets(from: gate, expectedScope: expectedScope, store: store, accountStore: bindings) }
        while !(await gate.started) { await Task.yield() }
        bindings.clearBinding()
        await gate.resume()
        await refresh.value
        XCTAssertEqual(try store.read(), empty)
    }

    func testWidgetRefreshCannotRelabelOriginalInvocationAfterABA() async throws {
        let invocation = try await IntentRepositorySession.open(provider)
        let store = WidgetSnapshotStore(fileURL: root.appendingPathComponent("projection.json"), accountDefaults: defaults)
        try store.write(.empty)
        let b = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("intent-account-b"))
        try bindings.saveBinding(b)
        try bindings.saveBinding(binding)
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: invocation.repository,
            expectedScope: invocation.widgetScope, store: store, accountStore: bindings)
        XCTAssertEqual(try store.read(), .empty)
    }

    func testProjectionFailureDoesNotUndoDurableIntentStage() async throws {
        let invocation = try await IntentRepositorySession.open(provider)
        let capture = CreateTaskIntent(repositoryProvider: provider)
        capture.title = "Durable offline capture"
        let result = try await capture.perform()
        XCTAssertEqual(result.value?.synchronizationStatus, "pending")
        // A missing projection container must remain best effort after staging.
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: invocation.repository,
            expectedScope: invocation.widgetScope, store: WidgetSnapshotStore(fileURL: nil), accountStore: bindings)
        let snapshot = try await invocation.repository.snapshot()
        XCTAssertEqual(snapshot.outbox.count, 1)
        XCTAssertEqual(snapshot.taskProjections.count, 1)
    }

    func testSignOutStillRetiresSessionWhenProjectionCleanupFails() async throws {
        let repo = try await provider.repository()
        var events: [String] = []
        let effects = AccountRuntimeEffects(
            clearCredentials: { events.append("credentials") },
            clearBinding: { self.bindings.clearBinding(); events.append("binding") },
            clearProjection: { events.append("projection"); throw CocoaError(.fileWriteNoPermission) },
            reloadWidgets: { events.append("reload") },
            invalidateEngine: { _ in events.append("invalidate") })
        let session = AppRepositoryWorkspaceSession(open: { repo }, effects: effects)
        await session.start()
        let oldModel = try XCTUnwrap(session.model)
        await session.signOut()
        XCTAssertEqual(events, ["credentials", "binding", "projection", "reload", "invalidate"])
        XCTAssertNil(session.model)
        XCTAssertTrue(session.needsSignIn)
        XCTAssertFalse(session.isLoading)
        XCTAssertNotNil(session.failure)
        XCTAssertThrowsError(try bindings.activeBinding())
        let saved = await oldModel.add(title: "Retired action", description: "", projectID: nil)
        XCTAssertFalse(saved)
    }

    func testCredentialDeletionFailurePreservesLiveSessionAndAllowsRetry() async throws {
        let repo = try await provider.repository()
        var rejectClear = true
        var cleanupCount = 0
        let effects = AccountRuntimeEffects(
            clearCredentials: { if rejectClear { throw CocoaError(.fileWriteNoPermission) } },
            clearBinding: { self.bindings.clearBinding(); cleanupCount += 1 },
            clearProjection: {}, reloadWidgets: {}, invalidateEngine: { _ in })
        let session = AppRepositoryWorkspaceSession(open: { repo }, effects: effects)
        await session.start()
        let oldModel = try XCTUnwrap(session.model)
        await session.signOut()
        XCTAssertTrue(session.model === oldModel)
        XCTAssertEqual(try bindings.activeBinding(), binding)
        XCTAssertEqual(cleanupCount, 0)
        XCTAssertFalse(session.needsSignIn)
        XCTAssertNotNil(session.syncIssue, "A live workspace must show the credential-deletion failure")
        rejectClear = false
        await session.signOut()
        XCTAssertNil(session.model)
        XCTAssertTrue(session.needsSignIn)
        XCTAssertEqual(cleanupCount, 1)
    }

    func testSignOutCancelsAuthenticatedSyncBeforeNotificationCleanupSuspends() async throws {
        var events: [String] = []
        var paused: CheckedContinuation<Void, Never>?
        let cleanupStarted = expectation(description: "Sign-out notification cleanup suspended")
        var started = false
        let effects = AccountRuntimeEffects(loadCredentials: { nil }, clearCredentials: { events.append("credentials") },
            clearBinding: {}, clearProjection: {}, reloadWidgets: {},
            invalidateEngine: { _ in events.append("sync retired") },
            reconcileNotifications: { _ in
                if !started { return }
                events.append("notification cleanup")
                await withCheckedContinuation {
                    paused = $0
                    cleanupStarted.fulfill()
                }
            })
        let session = AppRepositoryWorkspaceSession(open: { try await self.provider.repository() }, effects: effects, usesAccount: true)
        await session.start()
        started = true
        let signOut = Task { await session.signOut() }
        await fulfillment(of: [cleanupStarted], timeout: 3)
        XCTAssertEqual(events, ["credentials", "sync retired", "notification cleanup"])
        paused?.resume()
        await signOut.value
        XCTAssertTrue(session.needsSignIn)
    }

    func testSignedOutStartupReachesSignInDespiteProjectionFailure() async throws {
        var events: [String] = []
        let effects = AccountRuntimeEffects(loadCredentials: { nil }, clearCredentials: {},
            clearBinding: { self.bindings.clearBinding(); events.append("binding") },
            clearProjection: { events.append("projection"); throw CocoaError(.fileWriteNoPermission) },
            reloadWidgets: { events.append("reload") }, invalidateEngine: { _ in })
        let session = AppRepositoryWorkspaceSession(open: {
            XCTFail("Signed-out startup must not open a repository")
            return try await self.provider.repository()
        }, effects: effects, usesAccount: true)
        await session.start()
        XCTAssertEqual(events, ["binding", "projection", "reload"])
        XCTAssertTrue(session.needsSignIn)
        XCTAssertFalse(session.isLoading)
        XCTAssertNil(session.model)
        XCTAssertNotNil(session.failure)
    }

    func testRetiredWindowCannotPublishSuspendedRefreshOrStageAnotherWrite() async throws {
        let base = try await provider.repository()
        try await base.cacheConfirmed([task("old-window-task")])
        let gate = AccountSnapshotGate(base: base)
        let window = RepositoryWorkspaceModel(repository: gate, accountWorkspace: true)
        let read = Task { await window.refresh() }
        while !(await gate.started) { await Task.yield() }
        window.retire()
        await gate.resume()
        await read.value
        XCTAssertNil(window.snapshot)
        let saved = await window.add(title: "Old focused command", description: "", projectID: nil)
        XCTAssertFalse(saved)
        let after = try await base.snapshot()
        XCTAssertTrue(after.outbox.isEmpty)
    }
}

private struct BoundTestProvider: RepositoryProviding {
    let base: any TaskRepository
    let bindings: ActiveBindingStore
    var accountGeneration: String? { bindings.generation }
    func activeBinding() throws -> WorkspaceBinding { try bindings.activeBinding() }
    func repository() async throws -> any TaskRepository { base }
}

private actor AccountSnapshotGate: TaskRepository, RepositoryTestForwarding {
    let base: any TaskRepository
    var underlying: any TaskRepository { base }
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    init(base: any TaskRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot {
        let snapshot = try await base.snapshot()
        await withCheckedContinuation { continuation = $0; started = true }
        return snapshot
    }
    func resume() { continuation?.resume(); continuation = nil }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await base.stage(request, entryId: entryId, createdAt: createdAt)
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws {
        try await base.transition(entryId, to: state, error: error)
    }
}

private actor AccountStageGate: TaskRepository, RepositoryTestForwarding {
    let base: any TaskRepository
    var underlying: any TaskRepository { base }
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    init(base: any TaskRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot { try await base.snapshot() }
    func resume() { continuation?.resume(); continuation = nil }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        await withCheckedContinuation { continuation = $0; started = true }
        return try await base.stage(request, entryId: entryId, createdAt: createdAt)
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws {
        try await base.transition(entryId, to: state, error: error)
    }
}
