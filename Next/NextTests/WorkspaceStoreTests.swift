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
        await waitForAsyncStoreWork()

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, true)

        await waitForAsyncStoreWork()
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)
    }

    func testWriteFailureRollsBackOptimisticToggleAndShowsBanner() async throws {
        let fixture = try makeStoreFixture(mode: .throwError)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForAsyncStoreWork()

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .completed)

        await waitForAsyncStoreWork()

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)
        XCTAssertNotNil(fixture.store.bannerMessage)
    }

    func testConflictRollsBackOptimisticToggleAndShowsBanner() async throws {
        let fixture = try makeStoreFixture(mode: .conflict)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForAsyncStoreWork()

        fixture.store.toggleTaskCompletion(taskID: fixture.task.id)
        await waitForAsyncStoreWork()

        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.effectiveStatus, .active)
        XCTAssertEqual(fixture.store.task(for: fixture.task.id)?.isCompletedCheckbox, false)
        XCTAssertNotNil(fixture.store.bannerMessage)
    }

    func testRapidToggleSaturationResolvesToFinalSequentialIntent() async throws {
        let fixture = try makeStoreFixture(mode: .success)
        fixture.store.linkWorkspaceFolder(at: fixture.rootURL)
        await waitForAsyncStoreWork()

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
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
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
        store.linkWorkspaceFolder(at: rootURL)
        await waitForAsyncStoreWork()
        
        XCTAssertEqual(store.projectTaskGroups.count, 1)
        let group = try XCTUnwrap(store.projectTaskGroups.first)
        XCTAssertEqual(group.tasks.count, 2)
        XCTAssertEqual(group.tasks[0].id, task1.id)
        XCTAssertEqual(group.tasks[1].id, task2.id)
        
        // Reorder tasks: move task1 (index 0) after task2 (offset 2)
        store.reorderTasks(in: group, fromOffsets: IndexSet(integer: 0), toOffset: 2)
        
        // Optimistic check: immediately swapped?
        XCTAssertEqual(store.projectTaskGroups.first?.tasks.count, 2)
        XCTAssertEqual(store.projectTaskGroups.first?.tasks[0].id, task2.id)
        XCTAssertEqual(store.projectTaskGroups.first?.tasks[1].id, task1.id)
        
        // Let background task complete and re-read
        await waitForAsyncStoreWork()
        
        // Verify file was written
        let updatedContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(updatedContent, "- [ ] Task 2 [status: active]\n- [ ] Task 1 [status: active]")
    }

    private func makeStoreFixture(mode: FakeVaultWorker.Mode) throws -> (rootURL: URL, task: TaskItem, store: WorkspaceStore) {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Test task [status: active]", fileURL: fileURL)
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL, mode: mode)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        return (rootURL, task, store)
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
