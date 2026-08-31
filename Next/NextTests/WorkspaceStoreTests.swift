import XCTest
@testable import Next

@MainActor
final class WorkspaceStoreTests: XCTestCase {
    func testStoreMutationMethodsDispatchThroughTaskMutatingService() throws {
        let task = try makeTask(
            rawLine: "- [ ] Dispatch me [status: active]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let mutationService = RecordingTaskMutationService()
        let store = WorkspaceStore(
            worker: FakeVaultWorker(tasks: [task], generalTasksURL: task.sourceFileURL),
            rolloverScheduler: SpyRolloverScheduler(),
            taskMutationService: mutationService
        )

        store.scheduleTask(task, on: "2026-06-14", timeWindow: "09:00")
        store.completeTask(task)
        store.updateTaskDescription(task, newDescription: "Updated")
        store.deleteTask(taskID: task.id)

        XCTAssertEqual(mutationService.calls, [
            "schedule:2026-06-14:09:00",
            "complete",
            "description:Updated",
            "delete:\(task.id)"
        ])
    }

    func testStoreBookmarkMethodsDispatchThroughBookmarkStorageService() throws {
        let bookmarkStorage = RecordingBookmarkStorageService()
        let worker = FakeVaultWorker(
            tasks: [],
            generalTasksURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let scheduler = SpyRolloverScheduler()
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: scheduler,
            bookmarkStorage: bookmarkStorage
        )
        let rootURL = URL(fileURLWithPath: "/tmp/Vault")

        store.restoreBookmarkedVaultIfAvailable()
        store.linkWorkspaceFolder(at: rootURL)

        XCTAssertEqual(bookmarkStorage.calls, ["restore", "link:/tmp/Vault"])
    }

    func testEnsureProjectExistsReturnsExistingCaseInsensitiveRouteWithoutWriting() async throws {
        let rootURL = try makeTemporaryDirectory()
        let worker = FakeVaultWorker(
            tasks: [],
            routes: [ProjectVaultRoute(title: "Garden", noteURL: nil, tasksURL: nil)],
            generalTasksURL: rootURL.appendingPathComponent("General.tasks.md")
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyVaultSnapshot(
            tasks: [],
            routes: [ProjectVaultRoute(title: "Garden", noteURL: nil, tasksURL: nil)],
            generalTasksURL: rootURL.appendingPathComponent("General.tasks.md")
        )

        let resolvedName = try await store.ensureProjectExists(named: "garden")
        let createdNames = await worker.createdProjectNames

        XCTAssertEqual(resolvedName, "Garden")
        XCTAssertEqual(createdNames, [])
    }

    func testEnsureProjectExistsCreatesOnlyMissingProjectWithoutReloading() async throws {
        let rootURL = try makeTemporaryDirectory()
        let worker = FakeVaultWorker(
            tasks: [],
            generalTasksURL: rootURL.appendingPathComponent("General.tasks.md")
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyVaultSnapshot(
            tasks: [],
            routes: [],
            generalTasksURL: rootURL.appendingPathComponent("General.tasks.md")
        )

        let resolvedName = try await store.ensureProjectExists(named: "  Garden  ")
        let createdNames = await worker.createdProjectNames

        XCTAssertEqual(resolvedName, "Garden")
        XCTAssertEqual(createdNames, ["Garden"])
        XCTAssertTrue(store.projectRoutes.isEmpty)
    }

    func testOptimisticToggleUpdatesImmediatelyThenPersists() async throws {
        let fixture = try makeStoreFixture(mode: .success)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, true)

        await waitForAsyncStoreWork()
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)
    }

    func testConsecutiveSessionEditsRefreshConflictMetadataWithoutFullReload() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let stableID = "AB15C53B-1AC7-49E0-BE37-3A16C41B83B1"
        let originalLine = "- [ ] Original [status: active] <!-- id: \(stableID) -->"
        try originalLine.write(to: fileURL, atomically: true, encoding: .utf8)
        let modificationDate = try XCTUnwrap(
            try FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate] as? Date
        )
        let task = try makeTask(
            rawLine: originalLine,
            fileURL: fileURL,
            fileModificationDate: modificationDate
        )
        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(rootURL)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: PassthroughFileCoordinator()
        )
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: fileURL)

        store.updateTaskDescription(task, newDescription: "First edit")
        await waitForAsyncStoreWork()
        let firstEdit = try XCTUnwrap(store.task(for: task.id))
        XCTAssertEqual(firstEdit.displayDescription, "First edit")
        XCTAssertEqual(firstEdit.sourceLineHash, firstEdit.rawLine.sha256Digest)

        store.updateTaskDescription(firstEdit, newDescription: "Second edit")
        await waitForAsyncStoreWork()

        let secondEdit = try XCTUnwrap(store.task(for: task.id))
        XCTAssertEqual(secondEdit.displayDescription, "Second edit")
        XCTAssertEqual(secondEdit.sourceLineHash, secondEdit.rawLine.sha256Digest)
        XCTAssertTrue(
            try String(contentsOf: fileURL, encoding: .utf8).contains("- [ ] Second edit")
        )
    }

    func testWriteFailureRollsBackOptimisticToggleAndShowsBanner() async throws {
        let fixture = try makeStoreFixture(mode: .throwError)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)

        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)
        XCTAssertNotNil(fixture.store.bannerMessage)
    }

    func testConflictRollsBackOptimisticToggleAndShowsBanner() async throws {
        let fixture = try makeStoreFixture(mode: .conflict)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)
        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)
        XCTAssertNotNil(fixture.store.bannerMessage)
    }

    func testRapidToggleSaturationResolvesToFinalSequentialIntent() async throws {
        let fixture = try makeStoreFixture(mode: .success)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForStatus(.active, taskID: fixture.task.id, in: fixture.store)

        for _ in 0..<10 {
            fixture.store.toggleTaskCompletion(taskID: fixture.task.id)
        }

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)

        await waitForAsyncStoreWork()

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)
    }

    func testRetryingSameAIInjectionPersistsOnlyOneCleanTask() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: RecordingVaultFilePresenterManager())
        store.linkWorkspaceFolder(at: rootURL)
        await waitForAsyncStoreWork()

        let prompt = "Can you schedule an event tomorrow from 5-6 called flying"
        store.injectApprovedTask("- [ ] \(prompt) [status: active]", matching: prompt, preferredProjectTitle: nil)
        store.injectApprovedTask("- [ ] \(prompt) [status: active]", matching: prompt, preferredProjectTitle: nil)
        await waitForAsyncStoreWork()

        // Retrying after the first append has completed is also a no-op.
        store.injectApprovedTask("- [ ] \(prompt) [status: active]", matching: prompt, preferredProjectTitle: nil)
        await waitForAsyncStoreWork()

        let matchingTasks = store.currentTasks.filter { $0.displayDescription == "Flying" }
        XCTAssertEqual(matchingTasks.count, 1)
        XCTAssertEqual(matchingTasks.first?.rawLine.taskLineWithoutStableID, "- [ ] Flying [status: active]")
    }

    func testReorderTasksOptimisticallyUpdatesAndOverwritesFile() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        
        let task1 = try makeTask(rawLine: "- [ ] Task 1 [status: active]", fileURL: fileURL, lineNumber: 0)
        let task2 = try makeTask(rawLine: "- [ ] Task 2 [status: active]", fileURL: fileURL, lineNumber: 1)
        
        // Initial worker content is task1 and task2 in order
        let initialContent = "- [ ] Task 1 [status: active]\n- [ ] Task 2 [status: active]"
        let worker = FakeVaultWorker(tasks: [task1, task2], generalTasksURL: fileURL)
        try initialContent.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task1, task2], routes: [], generalTasksURL: fileURL)
        
        XCTAssertEqual(store.projectTaskGroups.count, 1)
        let group = try XCTUnwrap(store.projectTaskGroups.first)
        XCTAssertEqual(group.tasks.count, 2)
        XCTAssertEqual(group.tasks[0].id, task1.id)
        XCTAssertEqual(group.tasks[1].id, task2.id)
        
        // Reorder tasks: move task1 (index 0) after task2 (offset 2)
        store.reorderTasks(in: group, fromOffsets: IndexSet(integer: 0), toOffset: 2)
        
        // The UI remains on the last confirmed state until the atomic disk transaction commits.
        XCTAssertEqual(store.projectTaskGroups.first?.tasks.count, 2)
        XCTAssertEqual(store.projectTaskGroups.first?.tasks[0].id, task1.id)
        XCTAssertEqual(store.projectTaskGroups.first?.tasks[1].id, task2.id)
        
        // Let background task complete and re-read
        try await Task.sleep(nanoseconds: 1_000_000_000)

        XCTAssertEqual(store.projectTaskGroups.first?.tasks[0].displayDescription, task2.displayDescription)
        XCTAssertEqual(store.projectTaskGroups.first?.tasks[1].displayDescription, task1.displayDescription)
        
        // Verify file was written
        let updatedContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(updatedContent, "- [ ] Task 2 [status: active]\n- [ ] Task 1 [status: active]")
    }

    func testExternalEditReparsesOnlyChangedLedgerAndPreservesStableTaskIdentity() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let firstID = "0E0A3F31-5609-42D1-8349-834079E1B6E3"
        let secondID = "A3880EA4-7DF5-4A70-9B99-9EF3B87A8B4C"
        let first = try makeTask(rawLine: "- [ ] First [status: active] <!-- id: \(firstID) -->", fileURL: fileURL, lineNumber: 0)
        let second = try makeTask(rawLine: "- [ ] Selected [status: active] <!-- id: \(secondID) -->", fileURL: fileURL, lineNumber: 1)
        try "\(first.rawLine)\n\(second.rawLine)".write(to: fileURL, atomically: true, encoding: .utf8)
        let presenter = RecordingVaultFilePresenterManager()
        let store = WorkspaceStore(worker: FakeVaultWorker(tasks: [first, second], generalTasksURL: fileURL), rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: presenter)
        store.linkWorkspaceFolder(at: rootURL)
        await waitForAsyncStoreWork()

        try "- [ ] New line above [status: active] <!-- id: 658B541B-8785-4E80-9D08-289E54DCDEBA -->\n\(first.rawLine)\n\(second.rawLine)".write(to: fileURL, atomically: true, encoding: .utf8)
        presenter.send(.changed(fileURL))
        await waitForAsyncStoreWork()

        XCTAssertEqual(store.task(for: second.id)?.id, second.id)
        XCTAssertEqual(store.task(for: second.id)?.sourceLineNumber, 2)
        XCTAssertEqual(store.currentTasks.count, 3)
    }

    func testExternalRenameUpdatesLedgerMapping() async throws {
        let rootURL = try makeTemporaryDirectory()
        let oldURL = rootURL.appendingPathComponent("General.tasks.md")
        let newURL = rootURL.appendingPathComponent("Renamed.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Renamed [status: active] <!-- id: 6919B60C-1FB4-4A69-9649-0D9636CC9D92 -->", fileURL: oldURL)
        try task.rawLine.write(to: newURL, atomically: true, encoding: .utf8)
        let presenter = RecordingVaultFilePresenterManager()
        let store = WorkspaceStore(worker: FakeVaultWorker(tasks: [task], generalTasksURL: oldURL), rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: presenter)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: oldURL)

        presenter.send(.moved(from: oldURL, to: newURL))
        await waitForAsyncStoreWork()

        XCTAssertEqual(store.currentGeneralTasksURL, newURL)
        XCTAssertEqual(store.task(for: task.id)?.sourceFileURL, newURL)
        XCTAssertTrue(presenter.presentedURLs.contains(newURL))
    }

    func testExternalDeletionRemovesLedgerTasksAndMarksVaultUnavailable() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Deleted [status: active] <!-- id: 69D46302-D700-4F74-B466-826C7D06B2BC -->", fileURL: fileURL)
        let presenter = RecordingVaultFilePresenterManager()
        let store = WorkspaceStore(worker: FakeVaultWorker(tasks: [task], generalTasksURL: fileURL), rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: presenter)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: fileURL)

        presenter.send(.deleted(fileURL))
        await waitForAsyncStoreWork()

        XCTAssertTrue(store.currentTasks.isEmpty)
        XCTAssertNil(store.currentGeneralTasksURL)
        XCTAssertEqual(store.vaultAvailabilityState, .deletedExternally(fileName: "General.tasks.md"))
        XCTAssertFalse(presenter.presentedURLs.contains(fileURL))
    }

    func testAtomicReplacementDeletionCallbackKeepsLedgerWhenFileStillExists() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let rawLine = "- [ ] Still here [status: active] <!-- id: 2B85DCAC-428E-454B-872A-69AB8421CA71 -->"
        try rawLine.write(to: fileURL, atomically: true, encoding: .utf8)
        let task = try makeTask(rawLine: rawLine, fileURL: fileURL)
        let presenter = RecordingVaultFilePresenterManager()
        let store = WorkspaceStore(
            worker: FakeVaultWorker(tasks: [task], generalTasksURL: fileURL),
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: presenter
        )
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: fileURL)

        presenter.send(.deleted(fileURL))
        await waitForAsyncStoreWork()

        XCTAssertNotNil(store.currentGeneralTasksURL)
        XCTAssertEqual(store.currentTasks.count, 1)
        XCTAssertEqual(store.vaultAvailabilityState, .available)
        XCTAssertNotEqual(
            store.bannerMessage,
            "Vault file was deleted outside Next: General.tasks.md"
        )
    }

    func testReviewModeFiltersPastDueAndCompletedTasks() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let completed = try makeTask(rawLine: "- [x] Done task [status: completed] [date: 2026-08-01]", fileURL: fileURL, lineNumber: 1)
        let pastDue = try makeTask(rawLine: "- [ ] Past due [status: scheduled] [date: 2026-07-01]", fileURL: fileURL, lineNumber: 2)
        let active = try makeTask(rawLine: "- [ ] Active task [status: active]", fileURL: fileURL, lineNumber: 3)

        let worker = FakeVaultWorker(tasks: [completed, pastDue, active], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [completed, pastDue, active], routes: [], generalTasksURL: fileURL)

        let allTasks = store.allTasks
        let pastDueFiltered = allTasks.filter { task in
            let isDone = task.isCompletedCheckbox || task.effectiveStatus == .completed
            guard !isDone, let date = task.scheduledDate else { return false }
            return date < "2026-08-01"
        }

        XCTAssertEqual(pastDueFiltered.count, 1)
        XCTAssertEqual(pastDueFiltered.first?.id, pastDue.id)
    }

    private func makeStoreFixture(mode: FakeVaultWorker.Mode) throws -> (rootURL: URL, task: TaskItem, store: WorkspaceStore) {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Test task [status: active]", fileURL: fileURL)
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL, mode: mode)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: RecordingVaultFilePresenterManager())
        return (rootURL, task, store)
    }

    private func waitForStatus(
        _ status: TaskLifecycleStatus,
        taskID: TaskItem.ID,
        in store: WorkspaceStore,
        timeout: TimeInterval = 3
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if store.task(for: taskID)?.effectiveStatus == status { return }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
    }
}

private final class RecordingVaultFilePresenterManager: VaultFilePresentationManaging {
    private(set) var presentedURLs: Set<URL> = []
    private var eventHandler: ((VaultFilePresentationEvent) -> Void)?

    func present(ledgerURLs: Set<URL>, eventHandler: @escaping (VaultFilePresentationEvent) -> Void) {
        presentedURLs = ledgerURLs.map(\.standardizedFileURL).reduce(into: Set<URL>()) { $0.insert($1) }
        self.eventHandler = eventHandler
    }

    func stopPresenting() {
        presentedURLs.removeAll()
        eventHandler = nil
    }

    func send(_ event: VaultFilePresentationEvent) {
        eventHandler?(event)
    }
}

@MainActor
private final class RecordingTaskMutationService: TaskMutating {
    private(set) var calls: [String] = []

    func scheduleTask(_ task: TaskItem, on date: String, timeWindow: String) {
        calls.append("schedule:\(date):\(timeWindow)")
    }

    func completeTask(_ task: TaskItem) {
        calls.append("complete")
    }

    func toggleTaskCompletion(_ task: TaskItem) {
        calls.append("toggle")
    }

    func updateTaskDescription(_ task: TaskItem, newDescription: String) {
        calls.append("description:\(newDescription)")
    }

    func updateTaskScheduledDate(_ task: TaskItem, newScheduledDate: String?) {
        calls.append("date:\(newScheduledDate ?? "nil")")
    }

    func setPriority(_ task: TaskItem, priority: TaskPriority?) {
        calls.append("priority:\(priority?.rawValue ?? "nil")")
    }

    func setEstimate(_ task: TaskItem, estimate: TimeInterval?) {
        calls.append("estimate:\(estimate.map { String($0) } ?? "nil")")
    }

    func deleteTask(taskID: TaskItem.ID) {
        calls.append("delete:\(taskID)")
    }

    func moveTask(_ task: TaskItem, toProject projectTitle: String) {
        calls.append("move:\(projectTitle)")
    }

    func assignDate(_ task: TaskItem, date: String) {
        calls.append("assign:\(date)")
    }

    func createTask(
        description: String,
        projectTitle: String?,
        scheduledDate: String?,
        scheduledTimeWindow: String?
    ) {
        calls.append("create:\(description)")
    }

    func appendAIContext(_ text: String, matching prompt: String) {
        calls.append("context:\(prompt)")
    }

    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?) {
        calls.append("inject:\(prompt)")
    }

    func injectTasks(_ linesByProject: [String: [String]]) async throws {
        calls.append("injectTasks:\(linesByProject.count)")
    }

    func toggleCompletion(for block: ScheduleBlock) {
        calls.append("toggleBlock:\(block.id)")
    }

    func updateTaskInterval(for block: ScheduleBlock, to newInterval: TimeIntervalBlock) {
        calls.append("updateInterval:\(block.id):\(newInterval.rawValue)")
    }

    func updateProjectColor(for projectTitle: String, to newPalette: ProjectPalette) {
        calls.append("updateProjectColor:\(projectTitle):\(newPalette.rawValue)")
    }

    func updateTaskProperties(for block: ScheduleBlock, newDescription: String, newDate: String?, newInterval: TimeIntervalBlock?) {
        calls.append("updateProperties:\(block.id):\(newDescription):\(newDate ?? "nil"):\(newInterval?.rawValue ?? "nil")")
    }

    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int) {
        calls.append("reorder:\(group.title):\(fromOffsets):\(toOffset)")
    }

    func removeTaskTiming(for block: ScheduleBlock) {
        calls.append("removeTiming:\(block.id)")
    }

    func applyBatch(_ requests: [BatchTaskMutationRequest]) {
        calls.append("applyBatch:\(requests.count)")
    }
}

@MainActor
private final class RecordingBookmarkStorageService: BookmarkStoring {
    private(set) var calls: [String] = []

    func restoreBookmarkedVaultIfAvailable(
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        calls.append("restore")
    }

    func linkWorkspaceFolder(
        at url: URL,
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        calls.append("link:\(url.path)")
    }

    func stopAccessingActiveVault() {
        calls.append("stop")
    }
}
