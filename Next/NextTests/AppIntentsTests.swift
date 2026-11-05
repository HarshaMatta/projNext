import AppIntents
import Foundation
import XCTest
@testable import Next

final class AppIntentsTests: XCTestCase {
    private var tempVaultURL: URL!
    private var worker: BackgroundVaultWorker!
    private var bookmarkResolver: StaticBookmarkResolver!
    private var securityScopeManager: AllowingSecurityScopeManager!

    override func setUp() async throws {
        try await super.setUp()
        tempVaultURL = try makeTemporaryDirectory()
        bookmarkResolver = StaticBookmarkResolver(result: .success(tempVaultURL))
        securityScopeManager = AllowingSecurityScopeManager()
        worker = BackgroundVaultWorker(
            bookmarkResolver: bookmarkResolver,
            securityScopeManager: securityScopeManager
        )
        try await worker.ensureVaultStructure(at: tempVaultURL)
    }

    override func tearDown() async throws {
        tempVaultURL = nil
        worker = nil
        bookmarkResolver = nil
        securityScopeManager = nil
        try await super.tearDown()
    }

    func testEntityQueryResolutionByIDAndSearchString() async throws {
        try await worker.createProjectFiles(named: "Work")

        let generalTasksURL = tempVaultURL.appendingPathComponent("General.tasks.md")
        let workTasksURL = tempVaultURL
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("Work.tasks.md")

        let line1 = "- [ ] Buy groceries [status: active] <!-- id: 11111111-1111-1111-1111-111111111111 -->"
        let line2 = "- [ ] Design UI layout [status: active] <!-- id: 22222222-2222-2222-2222-222222222222 -->"

        _ = try await worker.appendLine(line1, to: generalTasksURL, expectedModificationDate: nil)
        _ = try await worker.appendLine(line2, to: workTasksURL, expectedModificationDate: nil)

        let query = TaskEntityQuery(worker: worker, bookmarkResolver: bookmarkResolver)

        let allEntities = try await query.allEntities()
        XCTAssertEqual(allEntities.count, 2)

        let resolvedByID = try await query.entities(for: ["11111111-1111-1111-1111-111111111111"])
        XCTAssertEqual(resolvedByID.count, 1)
        XCTAssertEqual(resolvedByID.first?.title, "Buy groceries")
        XCTAssertEqual(resolvedByID.first?.project, "General")

        let resolvedBySearch = try await query.entities(matching: "Design")
        XCTAssertEqual(resolvedBySearch.count, 1)
        XCTAssertEqual(resolvedBySearch.first?.title, "Design UI layout")
        XCTAssertEqual(resolvedBySearch.first?.project, "Work")
    }

    func testCreateTaskIntentWritesToDiskAndReturnsEntity() async throws {
        let intent = CreateTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.title = "Draft release notes"
        intent.projectTitle = "Work"
        intent.scheduledDate = "2026-07-27"
        intent.scheduledTimeWindow = "10:00-11:00"

        let result = try await intent.perform()
        let createdEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(createdEntity.title, "Draft release notes")
        XCTAssertEqual(createdEntity.project, "Work")
        XCTAssertEqual(createdEntity.status, "scheduled")
        XCTAssertEqual(createdEntity.scheduledDate, "2026-07-27")
        XCTAssertEqual(createdEntity.scheduledTimeWindow, "10:00-11:00")
        XCTAssertFalse(createdEntity.isCompleted)

        let workTasksURL = tempVaultURL
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("Work.tasks.md")

        let contents = try await worker.readContents(of: workTasksURL)
        XCTAssertTrue(contents.contains("Draft release notes"))
        XCTAssertTrue(contents.contains("[date: 2026-07-27]"))
        XCTAssertTrue(contents.contains("[time: 10:00-11:00]"))
        XCTAssertTrue(contents.contains("[status: scheduled]"))
        XCTAssertTrue(contents.contains("<!-- id: \(createdEntity.id) -->"))
    }

    func testToggleTaskIntentFlipsCompletionAndPersists() async throws {
        let generalTasksURL = tempVaultURL.appendingPathComponent("General.tasks.md")
        let stableID = "33333333-3333-3333-3333-333333333333"
        let line = "-  [ ] Call doctor [status: active] <!-- id: \(stableID) -->"
        try (line + "\n").write(to: generalTasksURL, atomically: true, encoding: .utf8)

        let initialEntity = TaskEntity(
            id: stableID,
            title: "Call doctor",
            project: "General",
            status: "active",
            isCompleted: false
        )

        let intent = ToggleTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.task = initialEntity

        let result = try await intent.perform()
        let updatedEntity = try XCTUnwrap(result.value)

        XCTAssertTrue(updatedEntity.isCompleted)
        XCTAssertEqual(updatedEntity.status, "completed")

        let contents = try await worker.readContents(of: generalTasksURL)
        XCTAssertTrue(contents.contains("-  [x] Call doctor"))
        XCTAssertTrue(contents.contains("[status: completed]"))

        let uncompleteIntent = ToggleTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        uncompleteIntent.task = updatedEntity
        uncompleteIntent.value = false
        let uncompleteResult = try await uncompleteIntent.perform()
        let uncompletedEntity = try XCTUnwrap(uncompleteResult.value)
        XCTAssertFalse(uncompletedEntity.isCompleted)
        XCTAssertEqual(uncompletedEntity.status, "active")

        let uncompletedContents = try await worker.readContents(of: generalTasksURL)
        XCTAssertTrue(uncompletedContents.contains("-  [ ] Call doctor"))
        XCTAssertTrue(uncompletedContents.contains("[status: active]"))
    }

    func testToggleTaskIntentReResolvesCurrentStateBeforeWrite() async throws {
        let generalTasksURL = tempVaultURL.appendingPathComponent("General.tasks.md")
        let targetStableID = "44444444-4444-4444-4444-444444444444"

        let line0 = "- [ ] First task [status: active] <!-- id: 00000000-0000-0000-0000-000000000000 -->"
        let line1 = "- [ ] Target task [status: active] <!-- id: \(targetStableID) -->"

        _ = try await worker.appendLine(line0, to: generalTasksURL, expectedModificationDate: nil)
        _ = try await worker.appendLine(line1, to: generalTasksURL, expectedModificationDate: nil)

        // Stale entity (e.g. from an earlier snapshot before line drift)
        let staleEntity = TaskEntity(
            id: targetStableID,
            title: "Target task",
            project: "General",
            status: "active",
            isCompleted: false
        )

        // External modification inserts a line before Target task, moving it from line 1 to line 2
        let fileContents = try await worker.readContents(of: generalTasksURL)
        let lines = fileContents.components(separatedBy: "\n")
        var modifiedLines = lines
        modifiedLines.insert("- [ ] Inserted task [status: active] <!-- id: 55555555-5555-5555-5555-555555555555 -->", at: 1)
        try await worker.overwriteFile(at: generalTasksURL, with: modifiedLines.joined(separator: "\n"))

        // Invoke intent with stale entity
        let intent = ToggleTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.task = staleEntity

        let result = try await intent.perform()
        let updatedEntity = try XCTUnwrap(result.value)

        XCTAssertTrue(updatedEntity.isCompleted)
        XCTAssertEqual(updatedEntity.status, "completed")

        let finalContents = try await worker.readContents(of: generalTasksURL)
        let finalLines = finalContents.components(separatedBy: "\n").filter { !$0.isEmpty }

        XCTAssertEqual(finalLines.count, 3)
        XCTAssertTrue(finalLines[0].contains("First task"))
        XCTAssertTrue(finalLines[1].contains("Inserted task"))
        XCTAssertTrue(finalLines[2].contains("- [x] Target task"))
        XCTAssertTrue(finalLines[2].contains("[status: completed]"))
    }

    func testGetTasksForTodayIntentFiltersCorrectly() async throws {
        let generalTasksURL = tempVaultURL.appendingPathComponent("General.tasks.md")

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let todayStr = formatter.string(from: .now)
        let tomorrowStr = formatter.string(from: Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: .now)!)

        let todayLine = "- [ ] Today task [status: scheduled] [date: \(todayStr)] <!-- id: 66666666-6666-6666-6666-666666666666 -->"
        let tomorrowLine = "- [ ] Tomorrow task [status: scheduled] [date: \(tomorrowStr)] <!-- id: 77777777-7777-7777-7777-777777777777 -->"
        let activeLine = "- [ ] Unscheduled active task [status: active] <!-- id: 88888888-8888-8888-8888-888888888888 -->"

        _ = try await worker.appendLine(todayLine, to: generalTasksURL, expectedModificationDate: nil)
        _ = try await worker.appendLine(tomorrowLine, to: generalTasksURL, expectedModificationDate: nil)
        _ = try await worker.appendLine(activeLine, to: generalTasksURL, expectedModificationDate: nil)

        let intent = GetTasksForTodayIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.targetDate = todayStr

        let result = try await intent.perform()
        let entities = try XCTUnwrap(result.value)

        XCTAssertEqual(entities.count, 2)
        let titles = entities.map(\.title)
        XCTAssertTrue(titles.contains("Today task"))
        XCTAssertTrue(titles.contains("Unscheduled active task"))
        XCTAssertFalse(titles.contains("Tomorrow task"))
    }

    func testFocusFilterIntentAndNotificationScheduling() async throws {
        let intent = NextFocusFilterIntent()
        intent.targetProject = "Work"

        var postedProject: String?
        let expectation = expectation(description: "Focus filter notification")
        let token = NotificationCenter.default.addObserver(
            forName: .nextFocusFilterDidChange,
            object: nil,
            queue: .main
        ) { note in
            postedProject = note.object as? String
            expectation.fulfill()
        }

        _ = try await intent.perform()
        await fulfillment(of: [expectation], timeout: 2.0)
        XCTAssertEqual(postedProject, "Work")
        NotificationCenter.default.removeObserver(token)
    }

    func testBatchScheduleIntentRequestsPreviewWithoutClaimingWrite() async throws {
        let expectation = expectation(description: "week-plan request")
        let token = NotificationCenter.default.addObserver(
            forName: .nextBatchScheduleRequested,
            object: nil,
            queue: .main
        ) { _ in expectation.fulfill() }
        defer { NotificationCenter.default.removeObserver(token) }

        let result = try await BatchScheduleTasksIntent().perform()
        await fulfillment(of: [expectation], timeout: 2)
        XCTAssertTrue(String(describing: result).localizedCaseInsensitiveContains("Nothing has been scheduled"))
    }

    func testTimeTriggeredShortcutWithExplicitSourceDataCreatesScheduledTask() async throws {
        // Simulates a time-triggered Shortcut automation delivering explicit structured parameters
        try await worker.createProjectFiles(named: "Routines")

        let intent = CreateTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.title = "Review daily priorities"
        intent.projectTitle = "Routines"
        intent.scheduledDate = "2026-11-05"
        intent.scheduledTimeWindow = "09:00-09:30"

        let result = try await intent.perform()
        let createdEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(createdEntity.title, "Review daily priorities")
        XCTAssertEqual(createdEntity.project, "Routines")
        XCTAssertEqual(createdEntity.status, "scheduled")
        XCTAssertEqual(createdEntity.scheduledDate, "2026-11-05")
        XCTAssertEqual(createdEntity.scheduledTimeWindow, "09:00-09:30")
        XCTAssertFalse(createdEntity.isCompleted)

        let projectURL = tempVaultURL
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("Routines.tasks.md")
        let contents = try await worker.readContents(of: projectURL)
        XCTAssertTrue(contents.contains("Review daily priorities"))
        XCTAssertTrue(contents.contains("[date: 2026-11-05]"))
        XCTAssertTrue(contents.contains("[time: 09:00-09:30]"))
        XCTAssertTrue(contents.contains("[status: scheduled]"))
    }

    func testShortcutExecutionWhenDeviceLockedThrowsMissingBookmarkError() async throws {
        // Simulates iOS/macOS locked device state where security-scoped bookmark or data protection prevents vault access
        let lockedResolver = StaticBookmarkResolver(
            result: .failure(NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadNoPermissionError,
                userInfo: [NSLocalizedDescriptionKey: "The file couldn’t be opened because the device is locked."]
            ))
        )
        let intent = CreateTaskIntent(worker: worker, bookmarkResolver: lockedResolver)
        intent.title = "Background sync task"

        do {
            _ = try await intent.perform()
            XCTFail("Expected missingBookmark error when device is locked")
        } catch let error as TaskIntentError {
            XCTAssertEqual(error, TaskIntentError.missingBookmark)
            XCTAssertEqual(error.errorDescription, "The Next vault is not linked or accessible.")
        }
    }

    func testShortcutExecutionWithEmptyOrWhitespaceTitleThrowsInvalidTaskTitle() async throws {
        let intent = CreateTaskIntent(worker: worker, bookmarkResolver: bookmarkResolver)
        intent.title = "   \n\t  "

        do {
            _ = try await intent.perform()
            XCTFail("Expected invalidTaskTitle error for empty input")
        } catch let error as TaskIntentError {
            XCTAssertEqual(error, TaskIntentError.invalidTaskTitle)
            XCTAssertEqual(error.errorDescription, "Task title cannot be empty.")
        }
    }
}
