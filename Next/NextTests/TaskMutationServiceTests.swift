import XCTest
@testable import Next

@MainActor
final class TaskMutationServiceTests: XCTestCase {
    func testPriorityAndEstimateMutationsPersistCanonicalTokens() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Prepare launch [status: active]",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.setPriority(task, priority: .p2)
        try await Task.sleep(nanoseconds: 100_000_000)

        let priorityMutations = await worker.mutations
        let priorityMutation = try XCTUnwrap(priorityMutations.last)
        XCTAssertTrue(priorityMutation.updatedLine.contains("[priority: P2]"))
        XCTAssertEqual(store.task(for: task.id)?.priority, .p2)

        let priorityTask = try XCTUnwrap(store.task(for: task.id))
        service.setEstimate(priorityTask, estimate: 8_100)
        try await Task.sleep(nanoseconds: 100_000_000)

        let estimateMutations = await worker.mutations
        let estimateMutation = try XCTUnwrap(estimateMutations.last)
        XCTAssertTrue(estimateMutation.updatedLine.contains("[estimate: 2h15m]"))
        XCTAssertEqual(store.task(for: task.id)?.estimate, 8_100)
    }

    func testMultiProjectBatchUsesOneWorkerTransaction() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectsURL = rootURL.appendingPathComponent("01_Projects", isDirectory: true)
        let launchTasksURL = projectsURL.appendingPathComponent("Launch.tasks.md")
        let gardenTasksURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        let routes = [
            ProjectVaultRoute(title: "Launch", noteURL: nil, tasksURL: launchTasksURL),
            ProjectVaultRoute(title: "Garden", noteURL: nil, tasksURL: gardenTasksURL)
        ]
        let worker = FakeVaultWorker(tasks: [], routes: routes, generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [], routes: routes, generalTasksURL: generalTasksURL)

        try await store.injectApprovedTasks(
            [
                "Launch": [
                    "- [ ] Review design [status: active]",
                    "- [ ] Send update [status: active]"
                ],
                "Garden": [
                    "- [ ] Order soil [status: active]"
                ]
            ]
        )

        let callCount = await worker.batchAppendCallCount
        let appends = await worker.batchAppends
        XCTAssertEqual(callCount, 1)
        XCTAssertEqual(appends.count, 1)
        XCTAssertEqual(Set(appends[0].map(\.fileURL)), Set([launchTasksURL, gardenTasksURL]))
        XCTAssertTrue(try String(contentsOf: launchTasksURL, encoding: .utf8).contains("Review design"))
        XCTAssertTrue(try String(contentsOf: launchTasksURL, encoding: .utf8).contains("Send update"))
        XCTAssertTrue(try String(contentsOf: gardenTasksURL, encoding: .utf8).contains("Order soil"))
    }

    func testBatchFailurePropagatesWithoutReportingSuccess() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectsURL = rootURL.appendingPathComponent("01_Projects", isDirectory: true)
        let launchTasksURL = projectsURL.appendingPathComponent("Launch.tasks.md")
        let routes = [ProjectVaultRoute(title: "Launch", noteURL: nil, tasksURL: launchTasksURL)]
        let worker = FakeVaultWorker(
            tasks: [],
            routes: routes,
            generalTasksURL: generalTasksURL,
            mode: .throwError
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [], routes: routes, generalTasksURL: generalTasksURL)

        do {
            try await store.injectApprovedTasks(
                ["Launch": ["- [ ] New task [status: active]"]]
            )
            XCTFail("Expected batch injection to fail")
        } catch {
            XCTAssertEqual(error as? CocoaError, CocoaError(.fileWriteOutOfSpace))
        }

        let batchAppendCallCount = await worker.batchAppendCallCount
        XCTAssertEqual(batchAppendCallCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: launchTasksURL.path))
    }
}
