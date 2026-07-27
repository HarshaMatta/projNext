import XCTest
@testable import Next

@MainActor
final class RecurrenceEngineTests: XCTestCase {
    func testCompletingDailyTaskSpawnsNextInstanceForTomorrow() async throws {
        let tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Daily workout [status: active] [date: 2026-08-01] [repeat: daily]",
            fileURL: generalTasksURL,
            lineNumber: 1
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.completeTask(task)
        try await Task.sleep(nanoseconds: 200_000_000)

        let appends = await worker.batchAppends
        XCTAssertEqual(appends.count, 1)
        let newLines = appends[0].map(\.lines).flatMap { $0 }
        XCTAssertTrue(newLines.contains { line in
            line.contains("Daily workout") && line.contains("[date: 2026-08-02]") && line.contains("[repeat: daily]")
        })
    }
}
