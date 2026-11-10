import AppIntents
import Foundation
import XCTest
import NextCore
import NextDomain
import NextStorage
@testable import Next

final class AppIntentsTests: XCTestCase {
    private var tempDir: URL!
    private var repo: SQLiteRepository!
    private var binding: WorkspaceBinding!
    private var now: Instant!

    override func setUp() async throws {
        try await super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        binding = WorkspaceBinding(
            subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            workspaceId: try DomainID("workspace-test")
        )
        let dbURL = tempDir.appendingPathComponent("test.sqlite")
        repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)
        now = try Instant("2026-11-10T12:00:00Z")
    }

    override func tearDown() async throws {
        try? await repo.close()
        try? FileManager.default.removeItem(at: tempDir)
        repo = nil
        binding = nil
        tempDir = nil
        try await super.tearDown()
    }

    private func makeTask(
        id: String,
        title: String,
        project: DomainID? = nil,
        status: TaskStatus = .open,
        due: DueValue? = nil,
        recurrence: RecurrenceMembership? = nil,
        revision: Int64 = 1
    ) throws -> DomainRecord {
        let taskId = try DomainID(id)
        return .task(TaskRecord(
            metadata: RecordMetadata(
                id: taskId,
                workspaceId: binding.workspaceId,
                revision: revision,
                createdAt: now,
                updatedAt: now
            ),
            content: TaskContent(
                title: title,
                descriptionMarkdown: "Description for \(title)",
                sortKey: "ui1:0001",
                projectId: project,
                status: status,
                completedAt: status == .completed ? now : nil,
                due: due,
                recurrence: recurrence
            )
        ))
    }

    private func makeProject(id: String, title: String) throws -> DomainRecord {
        let projectId = try DomainID(id)
        return .project(ProjectRecord(
            metadata: RecordMetadata(
                id: projectId,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: ProjectContent(
                title: title,
                notesMarkdown: "Project notes",
                palette: "indigoIris"
            )
        ))
    }

    func testEntityQueryResolutionByIDAndSearchString() async throws {
        let workProject = try makeProject(id: "project-work", title: "Work")
        let task1 = try makeTask(id: "task-1", title: "Buy groceries")
        let task2 = try makeTask(id: "task-2", title: "Design UI layout", project: try DomainID("project-work"))

        try await repo.cacheConfirmed([workProject, task1, task2])

        let query = TaskEntityQuery(repository: repo)

        let allEntities = try await query.allEntities()
        XCTAssertEqual(allEntities.count, 2)

        let resolvedByID = try await query.entities(for: ["task-1"])
        XCTAssertEqual(resolvedByID.count, 1)
        XCTAssertEqual(resolvedByID.first?.title, "Buy groceries")
        XCTAssertEqual(resolvedByID.first?.project, "General")

        let resolvedBySearch = try await query.entities(matching: "Design")
        XCTAssertEqual(resolvedBySearch.count, 1)
        XCTAssertEqual(resolvedBySearch.first?.title, "Design UI layout")
        XCTAssertEqual(resolvedBySearch.first?.project, "Work")
    }

    func testCreateTaskIntentWritesToRepositoryAndReturnsEntity() async throws {
        let workProject = try makeProject(id: "project-work", title: "Work")
        try await repo.cacheConfirmed([workProject])

        let intent = CreateTaskIntent(repository: repo)
        intent.title = "Draft release notes"
        intent.projectTitle = "Work"
        intent.scheduledDate = "2026-11-20"
        intent.scheduledTimeWindow = "10:00-11:00"

        let result = try await intent.perform()
        let createdEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(createdEntity.title, "Draft release notes")
        XCTAssertEqual(createdEntity.project, "Work")
        XCTAssertEqual(createdEntity.status, "scheduled")
        XCTAssertEqual(createdEntity.scheduledDate, "2026-11-20")
        XCTAssertFalse(createdEntity.isCompleted)

        let snapshot = try await repo.snapshot()
        XCTAssertEqual(snapshot.outbox.count, 1)
        let outboxItem = snapshot.outbox[0]
        XCTAssertEqual(outboxItem.request.action, .createTask)
        XCTAssertEqual(outboxItem.request.expectedRevision, 0)
        XCTAssertEqual(outboxItem.request.data?["title"], .string("Draft release notes"))
        XCTAssertEqual(outboxItem.request.data?["projectId"], .string("project-work"))
        XCTAssertEqual(outboxItem.request.data?["due"], .object(["kind": .string("date"), "date": .string("2026-11-20")]))
    }

    func testSetTaskCompletionIntentIdempotency() async throws {
        let taskRecord = try makeTask(id: "task-doc", title: "Call doctor", revision: 1)
        try await repo.cacheConfirmed([taskRecord])

        let taskEntity = TaskEntity(
            id: "task-doc",
            title: "Call doctor",
            project: "General",
            status: "open",
            isCompleted: false
        )

        // 1. Mark completed
        let completeIntent = SetTaskCompletionIntent(repository: repo)
        completeIntent.task = taskEntity
        completeIntent.isCompleted = true

        let completeResult = try await completeIntent.perform()
        let updatedEntity = try XCTUnwrap(completeResult.value)
        XCTAssertTrue(updatedEntity.isCompleted)
        XCTAssertEqual(updatedEntity.status, "completed")

        var snapshot = try await repo.snapshot()
        XCTAssertEqual(snapshot.outbox.count, 1)
        XCTAssertEqual(snapshot.outbox[0].request.action, .completeTask)

        // 2. Mark completed again (idempotent no-op)
        let repeatIntent = SetTaskCompletionIntent(repository: repo)
        repeatIntent.task = updatedEntity
        repeatIntent.isCompleted = true

        let repeatResult = try await repeatIntent.perform()
        let repeatEntity = try XCTUnwrap(repeatResult.value)
        XCTAssertTrue(repeatEntity.isCompleted)

        snapshot = try await repo.snapshot()
        // No duplicate outbox mutation added!
        XCTAssertEqual(snapshot.outbox.count, 1)

        // 3. Acknowledge completion receipt, then reopen
        let receipt = MutationReceipt(
            receiptId: try DomainID("receipt-1"),
            mutationId: snapshot.outbox[0].request.mutationId,
            entityId: try DomainID("task-doc"),
            action: .completeTask,
            beforeRevision: 1,
            afterRevision: 2,
            sequence: 1
        )
        let confirmed = try makeTask(id: "task-doc", title: "Call doctor", status: .completed, revision: 2)
        try await repo.acknowledgeOutboxReceipt(entryId: snapshot.outbox[0].clientEntryId, receipt: receipt, confirmedRecord: confirmed)

        let reopenIntent = SetTaskCompletionIntent(repository: repo)
        reopenIntent.task = updatedEntity
        reopenIntent.isCompleted = false

        let reopenResult = try await reopenIntent.perform()
        let reopenedEntity = try XCTUnwrap(reopenResult.value)
        XCTAssertFalse(reopenedEntity.isCompleted)
        XCTAssertEqual(reopenedEntity.status, "open")

        snapshot = try await repo.snapshot()
        XCTAssertEqual(snapshot.outbox.count, 1)
        XCTAssertEqual(snapshot.outbox[0].request.action, .reopenTask)
    }

    func testRecurringTaskIntentCompletionSharesRecurrenceBehavior() async throws {
        // Acceptance Criteria 2: Intent completion shares recurrence behavior
        let recurrence = RecurrenceMembership.linked(
            ruleId: try DomainID("rule-water-plants"),
            occurrenceKey: "2026-11-10",
            occurrenceIndex: 1
        )
        let recurringTask = try makeTask(
            id: "task-recurring-water",
            title: "Water office plants",
            due: .date(try DateOnly("2026-11-10")),
            recurrence: recurrence,
            revision: 1
        )
        try await repo.cacheConfirmed([recurringTask])

        let taskEntity = TaskEntity(
            id: "task-recurring-water",
            title: "Water office plants",
            project: "General",
            status: "open",
            isCompleted: false,
            scheduledDate: "2026-11-10"
        )

        let intent = SetTaskCompletionIntent(repository: repo)
        intent.task = taskEntity
        intent.isCompleted = true

        let result = try await intent.perform()
        let completedEntity = try XCTUnwrap(result.value)
        XCTAssertTrue(completedEntity.isCompleted)

        let snapshot = try await repo.snapshot()
        // completeRecurringTask atomically creates 2 outbox entries: complete_task and create_task
        XCTAssertEqual(snapshot.outbox.count, 2)
        XCTAssertEqual(snapshot.outbox[0].request.action, .completeTask)
        XCTAssertEqual(snapshot.outbox[0].request.entityId, try DomainID("task-recurring-water"))
        XCTAssertEqual(snapshot.outbox[1].request.action, .createTask)

        // And the new next task occurrence is present in visible entities with incremented occurrenceIndex
        let allTasks = snapshot.taskProjections
        XCTAssertEqual(allTasks.count, 2)
        let nextOccurrence = allTasks.first(where: { $0.id.rawValue != "task-recurring-water" })
        XCTAssertNotNil(nextOccurrence)
        XCTAssertEqual(nextOccurrence?.content.title, "Water office plants")
        XCTAssertEqual(nextOccurrence?.content.status, .open)
        if case let .linked(ruleId, _, index) = nextOccurrence?.content.recurrence {
            XCTAssertEqual(ruleId, try DomainID("rule-water-plants"))
            XCTAssertEqual(index, 2)
        } else {
            XCTFail("Expected linked recurrence on next occurrence")
        }
    }

    func testToggleTaskIntentFlipsCompletionAndCorrectsConflation() async throws {
        // Acceptance Criteria 2: Correct set-completed versus toggle semantics
        let taskRecord = try makeTask(id: "task-toggle", title: "Exercise", revision: 1)
        try await repo.cacheConfirmed([taskRecord])

        let initialEntity = TaskEntity(
            id: "task-toggle",
            title: "Exercise",
            project: "General",
            status: "open",
            isCompleted: false
        )

        // 1. Initial toggle: open -> completed
        let toggleIntent = ToggleTaskIntent(repository: repo)
        toggleIntent.task = initialEntity
        let result1 = try await toggleIntent.perform()
        let entity1 = try XCTUnwrap(result1.value)
        XCTAssertTrue(entity1.isCompleted)

        var snapshot = try await repo.snapshot()
        let receipt = MutationReceipt(
            receiptId: try DomainID("receipt-toggle"),
            mutationId: snapshot.outbox[0].request.mutationId,
            entityId: try DomainID("task-toggle"),
            action: .completeTask,
            beforeRevision: 1,
            afterRevision: 2,
            sequence: 1
        )
        let confirmed = try makeTask(id: "task-toggle", title: "Exercise", status: .completed, revision: 2)
        try await repo.acknowledgeOutboxReceipt(entryId: snapshot.outbox[0].clientEntryId, receipt: receipt, confirmedRecord: confirmed)

        // 2. Second toggle: completed -> open
        let toggleAgain = ToggleTaskIntent(repository: repo)
        toggleAgain.task = entity1
        let result2 = try await toggleAgain.perform()
        let entity2 = try XCTUnwrap(result2.value)
        XCTAssertFalse(entity2.isCompleted)

        snapshot = try await repo.snapshot()
        let receipt2 = MutationReceipt(
            receiptId: try DomainID("receipt-toggle-2"),
            mutationId: snapshot.outbox[0].request.mutationId,
            entityId: try DomainID("task-toggle"),
            action: .reopenTask,
            beforeRevision: 2,
            afterRevision: 3,
            sequence: 2
        )
        let confirmed2 = try makeTask(id: "task-toggle", title: "Exercise", status: .open, revision: 3)
        try await repo.acknowledgeOutboxReceipt(entryId: snapshot.outbox[0].clientEntryId, receipt: receipt2, confirmedRecord: confirmed2)

        // 3. SetValueIntent explicitly passing explicitValue: false when already open
        // In the legacy code, this evaluated to `false || !isCompleted` = `true` (a bug!).
        // Here, it correctly remains false:
        var setValueFalse = ToggleTaskIntent(repository: repo)
        setValueFalse.task = entity2
        setValueFalse.explicitValue = false
        let result3 = try await setValueFalse.perform()
        let entity3 = try XCTUnwrap(result3.value)
        XCTAssertFalse(entity3.isCompleted)
    }

    func testGetTasksForTodayIntentFiltersCorrectly() async throws {
        let todayStr = "2026-11-10"
        let tomorrowStr = "2026-11-11"

        let todayTask = try makeTask(id: "task-today", title: "Today task", due: .date(try DateOnly(todayStr)))
        let tomorrowTask = try makeTask(id: "task-tomorrow", title: "Tomorrow task", due: .date(try DateOnly(tomorrowStr)))
        let activeTask = try makeTask(id: "task-active", title: "Unscheduled active task")

        try await repo.cacheConfirmed([todayTask, tomorrowTask, activeTask])

        let intent = GetTasksForTodayIntent(repository: repo)
        intent.targetDate = todayStr

        let result = try await intent.perform()
        let entities = try XCTUnwrap(result.value)

        XCTAssertEqual(entities.count, 2)
        let titles = entities.map(\.title)
        XCTAssertTrue(titles.contains("Today task"))
        XCTAssertTrue(titles.contains("Unscheduled active task"))
        XCTAssertFalse(titles.contains("Tomorrow task"))
    }

    func testBatchScheduleIntentRequestsPreviewWithoutClaimingWrite() async throws {
        // Acceptance Criteria 4: Unsupported integrations are labeled, not advertised as complete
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
        XCTAssertTrue(String(describing: result).localizedCaseInsensitiveContains("Automated background scheduling is not yet supported"))
    }

    func testWidgetSnapshotProjectorProjectsFromRepository() async throws {
        // Acceptance Criteria 1: Widget state refreshes after connector and intent edits
        let workProject = try makeProject(id: "project-work", title: "Work")
        let taskToday = try makeTask(id: "task-1", title: "Today task", project: try DomainID("project-work"), due: .date(try DateOnly("2026-11-10")))
        let taskCompleted = try makeTask(id: "task-2", title: "Done task", status: .completed, revision: 1)

        try await repo.cacheConfirmed([workProject, taskToday, taskCompleted])

        let snapshot = try await repo.snapshot()
        let widgetSnapshot = RepositoryWidgetSnapshotProjector.makeSnapshot(
            from: snapshot,
            now: Date(timeIntervalSince1970: 1794312000), // 2026-11-10
            calendar: Calendar(identifier: .gregorian)
        )

        // Categories should contain Inbox ("general") and "Work"
        XCTAssertTrue(widgetSnapshot.categories.contains(where: { $0.id == "general" }))
        XCTAssertTrue(widgetSnapshot.categories.contains(where: { $0.id == "project-work" }))
        let workCat = widgetSnapshot.categories.first(where: { $0.id == "project-work" })
        XCTAssertEqual(workCat?.openCount, 1)

        // Completion ring
        XCTAssertEqual(widgetSnapshot.completionRing.completed, 1)
        XCTAssertEqual(widgetSnapshot.completionRing.total, 2)
    }

    func testShortcutExecutionWithEmptyOrWhitespaceTitleThrowsInvalidTaskTitle() async throws {
        let intent = CreateTaskIntent(repository: repo)
        intent.title = "   \n\t  "

        do {
            _ = try await intent.perform()
            XCTFail("Expected invalidTaskTitle error for empty input")
        } catch let error as TaskIntentError {
            XCTAssertEqual(error, TaskIntentError.invalidTaskTitle)
            XCTAssertEqual(error.errorDescription, "Task title cannot be empty.")
        }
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
}
