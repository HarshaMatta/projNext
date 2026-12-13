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
        XCTAssertEqual(snapshot.outbox.count, 2)
        let outboxItem = snapshot.outbox[0]
        XCTAssertEqual(outboxItem.request.action, .createTask)
        XCTAssertEqual(outboxItem.request.expectedRevision, 0)
        XCTAssertEqual(outboxItem.request.data?["title"], .string("Draft release notes"))
        XCTAssertEqual(outboxItem.request.data?["projectId"], .string("project-work"))
        XCTAssertEqual(outboxItem.request.data?["due"], .null)
        let booking = try XCTUnwrap(snapshot.outbox.first { $0.request.action == .createSession })
        XCTAssertEqual(booking.request.data?["taskId"], .string(createdEntity.id))
        XCTAssertEqual(snapshot.scheduleProjection.sessions.count, 1)
        XCTAssertTrue(snapshot.scheduleProjection.deadlines.isEmpty)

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

    func testEveryWorkdayAndDeadlineSurviveReversedSessionIDs() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func local(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
        }
        func block(_ id: String, _ day: Int, _ hour: Int) throws -> DomainRecord {
            let formatter = ISO8601DateFormatter()
            return try .session(WorkSessionRecord(metadata: RecordMetadata(id: DomainID(id),
                workspaceId: binding.workspaceId, revision: 1, createdAt: now, updatedAt: now),
                content: SessionContent(taskId: DomainID("research"), timing: .resolved(
                    startAt: Instant(formatter.string(from: local(day, hour))),
                    endAt: Instant(formatter.string(from: local(day, hour + 1))), timeZoneId: "UTC"))))
        }
        try await repo.cacheConfirmed([
            makeTask(id: "research", title: "Research", due: .date(DateOnly("2026-11-13"))),
            makeTask(id: "backlog", title: "Backlog"),
            makeTask(id: "done", title: "Done", status: .completed, due: .date(DateOnly("2026-11-10"))),
            block("a", 12, 9), block("z", 10, 10), block("b", 10, 14)
        ])
        let snapshot = try await repo.snapshot()
        for day in 10...13 {
            let intent = GetTasksForTodayIntent(repository: repo)
            intent.targetDate = "2026-11-\(day)"
            intent.includeUnscheduled = false
            let result = try await intent.perform()
            let entities = try XCTUnwrap(result.value)
            let expected = day == 11 ? [] : ["research"]
            XCTAssertEqual(entities.map(\.id), expected)
            if day != 11 { XCTAssertEqual(entities.first?.deadline, "2026-11-13") }
            let widget = RepositoryWidgetSnapshotProjector.makeSnapshot(from: snapshot, now: try local(day, 8), calendar: calendar)
            XCTAssertEqual(widget.todayTasks.map(\.id), expected)
            XCTAssertEqual(widget.completionRing.total, 3)
            XCTAssertEqual(widget.categories.first?.openCount, 2)
            if day == 10 {
                XCTAssertEqual(widget.scheduleBlocks.map(\.id), ["z", "b"])
                XCTAssertEqual(widget.scheduleBlocks.first?.startTime, try local(10, 10))
                XCTAssertEqual(widget.todayTasks.first?.dueDate, try local(13, 0))
            }
            if day == 11 { XCTAssertEqual(widget.scheduleBlocks.map(\.id), ["a"]) }
        }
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

    // MARK: - NX-034 Tests: Model Safety, Batch Updates & Change Queries

    func testTitleSanitizationFlattensNewlinesPreservingWordBoundaries() throws {
        let input = "Task Title\nSecond Line\r\nThird Line"
        let output = try TaskInputValidator.validateTitle(input)
        XCTAssertEqual(output, "Task Title Second Line Third Line")
        XCTAssertFalse(output.contains("\n"))
        XCTAssertFalse(output.contains("\r"))
    }

    func testCreateTaskIntentFlattensMultilineTitlePreservingWordBoundaries() async throws {
        let intent = CreateTaskIntent(repository: repo)
        intent.title = "Call customer\nregarding contract renewal\r\nbefore 5pm"

        let result = try await intent.perform()
        let entity = try XCTUnwrap(result.value)

        XCTAssertEqual(entity.title, "Call customer regarding contract renewal before 5pm")
        XCTAssertFalse(entity.title.contains("\n"))
        XCTAssertFalse(entity.title.contains("\r"))
    }

    func testCreateTaskIntentRejectsInvalidCalendarDateFeb30() async throws {
        let intent = CreateTaskIntent(repository: repo)
        intent.title = "Review Q1 budget"
        intent.scheduledDate = "2026-02-30"

        do {
            _ = try await intent.perform()
            XCTFail("Expected invalidDate error")
        } catch let error as TaskIntentError {
            guard case .invalidDate(let dateStr) = error else {
                return XCTFail("Expected invalidDate, got \(error)")
            }
            XCTAssertEqual(dateStr, "2026-02-30")
        }
    }

    func testCreateTaskIntentRejectsInvalidTimeWindowAndLengthLimits() async throws {
        // Inverted time window
        let intentInverted = CreateTaskIntent(repository: repo)
        intentInverted.title = "Sprint Planning"
        intentInverted.scheduledTimeWindow = "16:00-15:00"

        do {
            _ = try await intentInverted.perform()
            XCTFail("Expected invalidTime error")
        } catch let error as TaskIntentError {
            guard case .invalidTime = error else {
                return XCTFail("Expected invalidTime, got \(error)")
            }
        }

        // Title length > 250
        let longTitle = String(repeating: "A", count: 251)
        let intentLong = CreateTaskIntent(repository: repo)
        intentLong.title = longTitle

        do {
            _ = try await intentLong.perform()
            XCTFail("Expected titleExceedsLengthLimit error")
        } catch let error as TaskIntentError {
            guard case .titleExceedsLengthLimit(let count, let max) = error else {
                return XCTFail("Expected titleExceedsLengthLimit, got \(error)")
            }
            XCTAssertEqual(count, 251)
            XCTAssertEqual(max, 250)
        }
    }

    func testCalendarBoundaryLeapDaysAndImpossibleDates() throws {
        XCTAssertEqual(try TaskInputValidator.validateDate("2024-02-29"), "2024-02-29")
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-02-29"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-02-30"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-04-31"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-13-45"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-00-10"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-01-00"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2026-01-32"))
        XCTAssertThrowsError(try TaskInputValidator.validateDate("1969-12-31"))
        XCTAssertEqual(try TaskInputValidator.validateDate("1970-01-01"), "1970-01-01")
        XCTAssertEqual(try TaskInputValidator.validateDate("2100-12-31"), "2100-12-31")
        XCTAssertThrowsError(try TaskInputValidator.validateDate("2101-01-01"))
        XCTAssertNil(try TaskInputValidator.validateDate(nil))
        XCTAssertNil(try TaskInputValidator.validateDate("   "))
    }

    func testTimeWindowBoundariesAndInversions() throws {
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("25:00"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("24:00"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("24:01"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("16:00-15:00"))
        XCTAssertEqual(try TaskInputValidator.validateTimeWindow("00:00-00:00"), "00:00-00:00")
        XCTAssertEqual(try TaskInputValidator.validateTimeWindow("23:00-24:00"), "23:00-24:00")
        XCTAssertEqual(try TaskInputValidator.validateTimeWindow("00:00-24:00"), "00:00-24:00")
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("24:00-24:00"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("23:00-24:01"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("9:00"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("09:0"))
        XCTAssertThrowsError(try TaskInputValidator.validateTimeWindow("12:60"))
    }

    func testTitleSanitizationAndInjectionAttacks() throws {
        let forgedComment = "Legitimate Title <!-- id: forged-uuid-9999 -->"
        let cleaned1 = try TaskInputValidator.validateTitle(forgedComment)
        XCTAssertEqual(cleaned1, "Legitimate Title")
        XCTAssertFalse(cleaned1.contains("<!--"))

        let multiline = "Line One\nLine Two\r\nLine Three"
        let cleaned2 = try TaskInputValidator.validateTitle(multiline)
        XCTAssertFalse(cleaned2.contains("\n"))
        XCTAssertFalse(cleaned2.contains("\r"))
        XCTAssertEqual(cleaned2, "Line One Line Two Line Three")

        let dirty = "Clean\u{0000}Title\u{0007}With\u{001B}Controls\u{007F}"
        let cleaned3 = try TaskInputValidator.validateTitle(dirty)
        XCTAssertEqual(cleaned3, "CleanTitleWithControls")

        let injectedMetadata = "Buy milk [status: completed] [date: 2026-01-01] [priority: P1]"
        let cleaned4 = try TaskInputValidator.validateTitle(injectedMetadata)
        XCTAssertEqual(cleaned4, "Buy milk")

        XCTAssertThrowsError(try TaskInputValidator.validateTitle("   <!-- id: only-comment -->   "))
        XCTAssertThrowsError(try TaskInputValidator.validateTitle("   [status: active]   "))

        let title250 = String(repeating: "A", count: 250)
        XCTAssertEqual(try TaskInputValidator.validateTitle(title250).count, 250)

        let title251 = String(repeating: "A", count: 251)
        XCTAssertThrowsError(try TaskInputValidator.validateTitle(title251))
    }

    func testProjectPathTraversalAttacks() throws {
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("../"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("../../Sensitive"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("General/../Secrets"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("Folder/Subfolder"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("Folder\\Subfolder"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("file:///etc"))
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName("Project\0Hidden"))

        let proj100 = String(repeating: "P", count: 100)
        XCTAssertEqual(try TaskInputValidator.validateProjectName(proj100), proj100)
        let proj101 = String(repeating: "P", count: 101)
        XCTAssertThrowsError(try TaskInputValidator.validateProjectName(proj101))

        XCTAssertEqual(try TaskInputValidator.validateProjectName(nil), "General")
        XCTAssertEqual(try TaskInputValidator.validateProjectName(""), "General")
        XCTAssertEqual(try TaskInputValidator.validateProjectName("   "), "General")
        XCTAssertEqual(try TaskInputValidator.validateProjectName("general"), "General")
    }

    func testPriorityAndTagBoundaries() throws {
        XCTAssertEqual(try TaskInputValidator.validatePriority("P1"), .p1)
        XCTAssertEqual(try TaskInputValidator.validatePriority("p2"), .p2)
        XCTAssertEqual(try TaskInputValidator.validatePriority("P3"), .p3)
        XCTAssertEqual(try TaskInputValidator.validatePriority("p4"), .p4)
        XCTAssertNil(try TaskInputValidator.validatePriority(nil))
        XCTAssertNil(try TaskInputValidator.validatePriority("  "))
        XCTAssertThrowsError(try TaskInputValidator.validatePriority("P0"))
        XCTAssertThrowsError(try TaskInputValidator.validatePriority("P5"))
        XCTAssertThrowsError(try TaskInputValidator.validatePriority("HIGH"))

        let validTags = try TaskInputValidator.validateTags(["work", "#urgent", "proj_next", "v-2", "WORK"])
        XCTAssertEqual(validTags, ["work", "urgent", "proj_next", "v-2"])

        XCTAssertThrowsError(try TaskInputValidator.validateTags(["tag with spaces"]))
        XCTAssertThrowsError(try TaskInputValidator.validateTags(["tag!special"]))
        XCTAssertThrowsError(try TaskInputValidator.validateTags([String(repeating: "t", count: 51)]))

        let twentyTags = (1...20).map { "tag\($0)" }
        XCTAssertEqual(try TaskInputValidator.validateTags(twentyTags).count, 20)
        let twentyOneTags = (1...21).map { "tag\($0)" }
        XCTAssertThrowsError(try TaskInputValidator.validateTags(twentyOneTags))
    }

    func testBatchUpdateTasksIntentValidBatchAppliesAllMutations() async throws {
        let task1 = try makeTask(id: "task-batch-1", title: "Original task 1")
        try await repo.cacheConfirmed([task1])

        let payload = """
        [
            {"action": "create", "title": "Batch created task", "project": "General", "date": "2026-11-15", "time": "10:00-11:00", "priority": "P1"},
            {"action": "complete", "id": "task-batch-1"},
            {"action": "create", "title": "Second created task", "project": "General"}
        ]
        """

        let intent = BatchUpdateTasksIntent(repository: repo, updatesJSON: payload)
        let result = try await intent.perform()
        let resultEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(resultEntity.appliedCount, 3)
        XCTAssertEqual(resultEntity.failedCount, 0)
        XCTAssertEqual(resultEntity.totalCount, 3)
        XCTAssertTrue(resultEntity.isSuccess)
        XCTAssertEqual(resultEntity.receipts.count, 3)

        let snapshot = try await repo.snapshot()
        let completedTask = snapshot.taskProjections.first(where: { $0.id.rawValue == "task-batch-1" })
        XCTAssertEqual(completedTask?.content.status, .completed)
        XCTAssertTrue(snapshot.taskProjections.contains(where: { $0.content.title == "Batch created task" }))
        XCTAssertTrue(snapshot.taskProjections.contains(where: { $0.content.title == "Second created task" }))
    }

    func testBatchUpdateTasksIntentPartialFailureReportsReceiptErrors() async throws {
        let task1 = try makeTask(id: "task-batch-partial-1", title: "Existing task")
        try await repo.cacheConfirmed([task1])

        let payload = """
        [
            {"action": "create", "title": "Valid task", "project": "General"},
            {"action": "create", "title": "Bad date task", "project": "General", "date": "2026-02-30"},
            {"action": "complete", "id": "non-existent-task-9999"}
        ]
        """

        let intent = BatchUpdateTasksIntent(repository: repo, updatesJSON: payload)
        let result = try await intent.perform()
        let resultEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(resultEntity.appliedCount, 1)
        XCTAssertEqual(resultEntity.failedCount, 2)
        XCTAssertFalse(resultEntity.isSuccess)
        XCTAssertEqual(resultEntity.receipts.count, 3)

        let applied = resultEntity.receipts.first(where: { $0.status == "applied" })
        XCTAssertNotNil(applied)
        XCTAssertEqual(applied?.action, "create")

        let failed = resultEntity.receipts.filter { $0.status == "failed" }
        XCTAssertEqual(failed.count, 2)

        let snapshot = try await repo.snapshot()
        XCTAssertTrue(snapshot.taskProjections.contains(where: { $0.content.title == "Valid task" }))
        XCTAssertFalse(snapshot.taskProjections.contains(where: { $0.content.title == "Bad date task" }))
    }

    func testBatchUpdateTasksIntentEmptyBatchReturnsZeroApplied() async throws {
        let intent = BatchUpdateTasksIntent(repository: repo, updatesJSON: "[]")
        let result = try await intent.perform()
        let resultEntity = try XCTUnwrap(result.value)

        XCTAssertEqual(resultEntity.appliedCount, 0)
        XCTAssertEqual(resultEntity.failedCount, 0)
        XCTAssertEqual(resultEntity.totalCount, 0)
        XCTAssertTrue(resultEntity.isSuccess)
    }

    func testBatchUpdateTasksIntentCorruptJSONThrowsMalformedPayloadError() async throws {
        let intent = BatchUpdateTasksIntent(repository: repo, updatesJSON: "{not_valid_json}")
        do {
            _ = try await intent.perform()
            XCTFail("Expected malformedBatchPayload")
        } catch let error as TaskIntentError {
            guard case .malformedBatchPayload = error else {
                return XCTFail("Expected malformedBatchPayload, got \(error)")
            }
        }
    }

    func testBatchUpdateCorruptJSONAndOversizedPayloads() async throws {
        let hugePayload = String(repeating: " ", count: 1_000_001)
        let intentHuge = BatchUpdateTasksIntent(repository: repo, updatesJSON: hugePayload)
        do {
            _ = try await intentHuge.perform()
            XCTFail("Expected validationFailed for > 1MB")
        } catch let error as TaskIntentError {
            guard case .validationFailed(let msg) = error else {
                return XCTFail("Expected validationFailed, got \(error)")
            }
            XCTAssertTrue(msg.contains("1MB"))
        }

        let manyOps = (1...101).map { "{\"action\": \"create\", \"title\": \"Task \($0)\"}" }.joined(separator: ",")
        let intentMany = BatchUpdateTasksIntent(repository: repo, updatesJSON: "[\(manyOps)]")
        do {
            _ = try await intentMany.perform()
            XCTFail("Expected validationFailed for > 100 ops")
        } catch let error as TaskIntentError {
            guard case .validationFailed(let msg) = error else {
                return XCTFail("Expected validationFailed, got \(error)")
            }
            XCTAssertTrue(msg.contains("100"))
        }
    }

    func testGetTaskChangesIntentDateFilteringReturnsOnlyModifiedSince() async throws {
        let oldInstant = try Instant("2026-11-01T10:00:00Z")
        let newInstant = try Instant("2026-11-10T15:00:00Z")

        let taskIdOld = try DomainID("task-old")
        let taskOld = DomainRecord.task(TaskRecord(
            metadata: RecordMetadata(
                id: taskIdOld,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: oldInstant,
                updatedAt: oldInstant
            ),
            content: TaskContent(title: "Old Task", sortKey: "ui1:0001", status: .open)
        ))

        let taskIdNew = try DomainID("task-new")
        let taskNew = DomainRecord.task(TaskRecord(
            metadata: RecordMetadata(
                id: taskIdNew,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: newInstant,
                updatedAt: newInstant
            ),
            content: TaskContent(title: "New Task", sortKey: "ui1:0002", status: .open)
        ))

        try await repo.cacheConfirmed([taskOld, taskNew])

        let cutoffDate = try Instant("2026-11-05T00:00:00Z").date
        let intent = GetTaskChangesIntent(repository: repo, sinceDate: cutoffDate)
        let result = try await intent.perform()
        let entities = try XCTUnwrap(result.value)

        XCTAssertEqual(entities.count, 1)
        XCTAssertEqual(entities.first?.title, "New Task")
    }

    func testGetTaskChangesIntentFutureDateReturnsEmptyResults() async throws {
        let task1 = try makeTask(id: "task-current", title: "Current Task")
        try await repo.cacheConfirmed([task1])

        let futureDate = Date().addingTimeInterval(86400 * 365) // 1 year in future
        let intent = GetTaskChangesIntent(repository: repo, sinceDate: futureDate)
        let result = try await intent.perform()
        let entities = try XCTUnwrap(result.value)

        XCTAssertTrue(entities.isEmpty)
    }

    func testGetTaskChangesIntentCursorFiltering() async throws {
        let task1 = try makeTask(id: "task-cursor-test", title: "Cursor Task")
        try await repo.cacheConfirmed([task1])

        let intent = GetTaskChangesIntent(repository: repo, cursor: "2026-11-01T00:00:00Z")
        let result = try await intent.perform()
        let entities = try XCTUnwrap(result.value)

        XCTAssertEqual(entities.count, 1)
        XCTAssertEqual(entities.first?.title, "Cursor Task")

        let invalidCursorIntent = GetTaskChangesIntent(repository: repo, cursor: "not-a-date")
        do {
            _ = try await invalidCursorIntent.perform()
            XCTFail("Expected validationFailed on bad cursor")
        } catch let error as TaskIntentError {
            guard case .validationFailed(let msg) = error else {
                return XCTFail("Expected validationFailed, got \(error)")
            }
            XCTAssertTrue(msg.contains("cursor"))
        }
    }

    func testLockedDevicePOSIX257ErrorMappingAndSiriBindingsIntegrity() {
        let cocoa257 = NSError(domain: NSCocoaErrorDomain, code: 257, userInfo: nil)
        let mappedCocoa = TaskIntentError.mapVaultError(cocoa257)
        XCTAssertEqual(mappedCocoa, .deviceLockedOrUnavailable)
        XCTAssertEqual(
            mappedCocoa.errorDescription,
            "Next cannot access your tasks while the device is locked. Please unlock your device."
        )

        let posix13 = NSError(domain: NSPOSIXErrorDomain, code: 13, userInfo: nil)
        let mappedPosix = TaskIntentError.mapVaultError(posix13)
        XCTAssertEqual(mappedPosix, .deviceLockedOrUnavailable)

        let descError = NSError(domain: "CustomDomain", code: 99, userInfo: [NSLocalizedDescriptionKey: "Device is locked"])
        let mappedDesc = TaskIntentError.mapVaultError(descError)
        XCTAssertEqual(mappedDesc, .deviceLockedOrUnavailable)
    }

    func testThreeDailyTriggersContract() async throws {
        // Daily Trigger 1: Morning Briefing at 08:00 (GetTasksForTodayIntent)
        let todayDue = DueValue.date(try DateOnly("2026-11-10"))
        let tomorrowDue = DueValue.date(try DateOnly("2026-11-11"))

        let todayTask = try makeTask(id: "task-today-trigger", title: "Morning Review", due: todayDue)
        let tomorrowTask = try makeTask(id: "task-tomorrow-trigger", title: "Tomorrow Work", due: tomorrowDue)
        try await repo.cacheConfirmed([todayTask, tomorrowTask])

        let morningIntent = GetTasksForTodayIntent(repository: repo)
        morningIntent.targetDate = "2026-11-10"
        let morningResult = try await morningIntent.perform()
        let morningTasks = try XCTUnwrap(morningResult.value)
        XCTAssertTrue(morningTasks.contains(where: { $0.title == "Morning Review" }))
        XCTAssertFalse(morningTasks.contains(where: { $0.title == "Tomorrow Work" }))

        // Daily Trigger 2: Midday Capture at 13:00 (CreateTaskIntent & SetTaskCompletionIntent)
        let middayCreateIntent = CreateTaskIntent(repository: repo)
        middayCreateIntent.title = "Midday Capture Note"
        middayCreateIntent.scheduledDate = "2026-11-10"
        let middayCreateResult = try await middayCreateIntent.perform()
        let createdEntity = try XCTUnwrap(middayCreateResult.value)
        XCTAssertEqual(createdEntity.title, "Midday Capture Note")

        let middayCompleteIntent = SetTaskCompletionIntent(repository: repo)
        middayCompleteIntent.task = TaskEntity(
            id: "task-today-trigger",
            title: "Morning Review",
            project: "General",
            status: "open",
            isCompleted: false
        )
        middayCompleteIntent.isCompleted = true
        let middayCompleteResult = try await middayCompleteIntent.perform()
        let completedEntity = try XCTUnwrap(middayCompleteResult.value)
        XCTAssertTrue(completedEntity.isCompleted)

        // Daily Trigger 3: Evening Review at 19:00 (GetTaskChangesIntent & BatchScheduleTasksIntent)
        let eveningChangesIntent = GetTaskChangesIntent(repository: repo, sinceDate: try Instant("2026-11-10T00:00:00Z").date)
        let eveningChangesResult = try await eveningChangesIntent.perform()
        let eveningChanges = try XCTUnwrap(eveningChangesResult.value)
        XCTAssertFalse(eveningChanges.isEmpty)

        let eveningScheduleIntent = BatchScheduleTasksIntent()
        let eveningScheduleResult = try await eveningScheduleIntent.perform()
        XCTAssertTrue(String(describing: eveningScheduleResult).localizedCaseInsensitiveContains("Nothing has been scheduled"))
    }
}
