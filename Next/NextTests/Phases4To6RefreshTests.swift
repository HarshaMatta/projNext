import NextDomain
import NextStorage
import SwiftUI
import XCTest
@testable import Next

@MainActor
final class Phases4To6RefreshTests: XCTestCase {
    private let binding = WorkspaceBinding(subject: UUID(), workspaceId: try! DomainID("ui-refresh-phases-4-6"))

    func testUnscheduledItemsTrackMultiSessionRemainingEffortAndSortNaturally() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-backlog"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Backlog task", due: nil, estimateSeconds: nil)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-partial"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Write launch brief", due: .date(DateOnly("2026-12-20")), estimateSeconds: 5400) // 90m
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-overdue"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Submit budget", due: .date(DateOnly("2026-12-15")), estimateSeconds: 1800) // 30m
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-done-booked"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Fully booked", due: .date(DateOnly("2026-12-18")), estimateSeconds: 1800)
            )),
            // 30m already booked on t-partial -> 60m left!
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-partial"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("t-partial"),
                    timing: .resolved(startAt: try Instant("2026-12-16T10:00:00Z"), endAt: try Instant("2026-12-16T10:30:00Z"), timeZoneId: "UTC")
                )
            )),
            // 30m fully covers t-done-booked -> excluded from unscheduled!
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-full"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("t-done-booked"),
                    timing: .resolved(startAt: try Instant("2026-12-16T11:00:00Z"), endAt: try Instant("2026-12-16T11:30:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let snapshot = try await repo.snapshot()
        let items = UnscheduledPlanningSupport.unscheduledItems(in: snapshot, now: now, zone: zone)

        XCTAssertEqual(items.map(\.task.id.rawValue), ["t-overdue", "t-partial", "t-backlog"])
        XCTAssertTrue(items[0].isOverdue)
        XCTAssertEqual(items[1].remainingMinutes, 60)
        XCTAssertTrue(items[1].metadataText.contains("60m left") || items[1].metadataText.contains("1h left"))
        XCTAssertEqual(UnscheduledPlanningSupport.defaultDropDurationMinutes(for: items[0].task, in: snapshot, now: now), 30)
        XCTAssertEqual(UnscheduledPlanningSupport.defaultDropDurationMinutes(for: items[1].task, in: snapshot, now: now), 60)
        XCTAssertEqual(UnscheduledPlanningSupport.defaultDropDurationMinutes(for: items[2].task, in: snapshot, now: now), 30)
    }

    func testAutoPlanPreviewsRespectExternalBusyIntervals() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-plan"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Design critique", due: .date(DateOnly("2026-12-16")), estimateSeconds: 3600)
            ))
        ])
        let snapshot = try await repo.snapshot()
        let task = try XCTUnwrap(snapshot.taskAndScheduleProjections().tasks.first)

        // Block 9:00-12:00 on Apple Calendar -> MakeTime must place into afternoon (13:00+)
        let busyEvent = ExternalCalendarEvent(
            id: "cal-1",
            title: "All-hands",
            start: try Instant("2026-12-16T09:00:00Z").date,
            end: try Instant("2026-12-16T12:00:00Z").date
        )

        let previews = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot,
            tasks: [task],
            days: [day],
            zone: zone,
            preferences: nil,
            externalEvents: [busyEvent],
            now: now
        )

        let block = try XCTUnwrap(previews.first)
        XCTAssertGreaterThanOrEqual(block.start, busyEvent.end)
    }

    func testGanttStoreDerivesFallbackSpansShiftsClampsAndPreventsCycles() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let fixed = try Instant("2026-12-15T12:00:00Z")
        let taskA = TaskRecord(
            metadata: try RecordMetadata(id: DomainID("g-a"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
            content: TaskContent(title: "Alpha", due: .date(try DateOnly("2026-12-20")), estimateSeconds: 1800)
        )
        let taskB = TaskRecord(
            metadata: try RecordMetadata(id: DomainID("g-b"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
            content: TaskContent(title: "Beta", due: nil, estimateSeconds: nil)
        )

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(taskA),
            .task(taskB),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("g-s1"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("g-b"),
                    timing: .resolved(startAt: try Instant("2026-12-17T09:00:00Z"), endAt: try Instant("2026-12-17T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let snapshot = try await repo.snapshot()
        let (tasks, schedule) = snapshot.taskAndScheduleProjections()
        let projA = try XCTUnwrap(tasks.first { $0.id.rawValue == "g-a" })
        let projB = try XCTUnwrap(tasks.first { $0.id.rawValue == "g-b" })
        let sessionsB = schedule.sessions.filter { $0.taskId == projB.id }

        let undo = WorkspaceUndoController()
        let store = ProjectGanttStore(workspaceId: binding.workspaceId, userDefaults: nil)

        // Fallback derivation
        let fallbackA = store.resolvedBar(for: projA, sessions: [], zone: zone)
        XCTAssertEqual(fallbackA.start?.rawValue, "2026-12-20")
        XCTAssertEqual(fallbackA.end?.rawValue, "2026-12-20")
        XCTAssertFalse(fallbackA.isExplicit)

        let fallbackB = store.resolvedBar(for: projB, sessions: sessionsB, zone: zone)
        XCTAssertEqual(fallbackB.start?.rawValue, "2026-12-17")
        XCTAssertFalse(fallbackB.isExplicit)

        // Explicit span + shift + Undo
        try store.setSpan(taskID: projA.id, start: DateOnly("2026-12-18"), end: DateOnly("2026-12-20"), undoController: undo)
        XCTAssertEqual(store.resolvedBar(for: projA, sessions: [], zone: zone).start?.rawValue, "2026-12-18")
        try store.shiftBar(taskID: projA.id, currentStart: DateOnly("2026-12-18"), currentEnd: DateOnly("2026-12-20"), byDays: 2, zone: zone, undoController: undo)
        XCTAssertEqual(store.resolvedBar(for: projA, sessions: [], zone: zone).start?.rawValue, "2026-12-20")
        XCTAssertEqual(store.resolvedBar(for: projA, sessions: [], zone: zone).end?.rawValue, "2026-12-22")

        await undo.performUndo()
        XCTAssertEqual(store.resolvedBar(for: projA, sessions: [], zone: zone).start?.rawValue, "2026-12-18")

        // Cycle prevention on dependencies
        store.toggleDependency(taskID: projB.id, predecessorID: projA.id)
        XCTAssertTrue(store.record(for: projB.id).dependsOnTaskIds.contains(projA.id))
        XCTAssertFalse(store.canAddDependency(taskID: projA.id, predecessorID: projB.id))
        store.toggleDependency(taskID: projA.id, predecessorID: projB.id)
        XCTAssertFalse(store.record(for: projA.id).dependsOnTaskIds.contains(projB.id))
    }

    func testQuickPlanSolverGeneratesPreviewsForAllFourIntents() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("q-due"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Ship quarterly deck", due: .date(try DateOnly("2026-12-18")), estimateSeconds: 3600)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("q-past"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Follow up on review", due: .date(try DateOnly("2026-12-19")), estimateSeconds: 1800)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("q-past-session"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("q-past"),
                    timing: .resolved(startAt: try Instant("2026-12-15T14:00:00Z"), endAt: try Instant("2026-12-15T14:30:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let snapshot = try await repo.snapshot()
        let dueTask = try XCTUnwrap(snapshot.taskAndScheduleProjections().tasks.first { $0.id.rawValue == "q-due" })

        let fillToday = QuickPlanSolver.generatePreviews(
            intent: .fillFreeTimeToday, in: snapshot, zone: zone, preferences: nil, externalEvents: [], now: now
        )
        XCTAssertFalse(fillToday.isEmpty)

        let weekDeadlines = QuickPlanSolver.generatePreviews(
            intent: .scheduleWeekDeadlines, in: snapshot, zone: zone, preferences: nil, externalEvents: [], now: now
        )
        XCTAssertFalse(weekDeadlines.isEmpty)

        let rescheduled = QuickPlanSolver.generatePreviews(
            intent: .reschedulePastUnfinished, in: snapshot, zone: zone, preferences: nil, externalEvents: [], now: now
        )
        XCTAssertEqual(rescheduled.first?.taskID.rawValue, "q-past")
        XCTAssertNotNil(rescheduled.first?.review?.move)

        let focus = QuickPlanSolver.generatePreviews(
            intent: .focusOnOneTask(dueTask), in: snapshot, zone: zone, preferences: nil, externalEvents: [], now: now
        )
        XCTAssertEqual(focus.count, 1)
        XCTAssertEqual(focus.first?.taskID.rawValue, "q-due")
    }

    func testTimelineAnchorHourIgnoresOvernightAndHonorsWorkingHours() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let fixed = try Instant("2026-12-15T12:00:00Z")

        let repoOvernight = InMemoryRepository(binding: binding)
        try await repoOvernight.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-1"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Overnight task", estimateSeconds: 3600)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-overnight"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: try DomainID("t-1"),
                    timing: .resolved(startAt: try Instant("2026-12-16T01:00:00Z"), endAt: try Instant("2026-12-16T02:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])
        let overnightSnap = await repoOvernight.snapshot()
        XCTAssertEqual(
            MultiDayTimelineCanvas.anchorHour(workingHoursStartMinute: 9 * 60, days: [day], sessions: overnightSnap.scheduleProjection.sessions, zone: zone),
            8
        )

        let repoEarly = InMemoryRepository(binding: binding)
        try await repoEarly.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-2"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Early task", estimateSeconds: 2700)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-early"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: try DomainID("t-2"),
                    timing: .resolved(startAt: try Instant("2026-12-16T07:00:00Z"), endAt: try Instant("2026-12-16T07:45:00Z"), timeZoneId: "UTC")
                )
            ))
        ])
        let earlySnap = await repoEarly.snapshot()
        XCTAssertEqual(
            MultiDayTimelineCanvas.anchorHour(workingHoursStartMinute: 9 * 60, days: [day], sessions: overnightSnap.scheduleProjection.sessions + earlySnap.scheduleProjection.sessions, zone: zone),
            6
        )
    }

    func testAutoPlanPreviewsAndAcceptAllWorkForOverdueTasks() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-11-20T12:00:00Z")
        let day1 = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let day2 = try PlanningDay(DateOnly("2026-12-17"), timeZone: zone)

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("over-1"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Overdue item", due: .date(try DateOnly("2026-12-01")), estimateSeconds: 1800)
            ))
        ])

        let initialSnapshot = await repo.snapshot()
        let overdueTask = try XCTUnwrap(initialSnapshot.taskAndScheduleProjections().tasks.first)
        let previews = UnscheduledPlanningSupport.autoPlanPreviews(
            in: initialSnapshot,
            tasks: [overdueTask],
            days: [day1, day2],
            zone: zone,
            preferences: WorkspacePlanningPreferences(),
            externalEvents: [],
            now: now
        )
        XCTAssertEqual(previews.count, 1)
        XCTAssertNil(previews[0].review)

        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        model.setPreviewBlocks(previews)
        let accepted = await model.acceptPreviewBlocks()
        XCTAssertTrue(accepted)
        XCTAssertTrue(model.previewBlocks.isEmpty)
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)
    }

    func testIsTaskScheduledAndCompactRangeAndEnsureDependency() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-unest"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Unestimated task", due: nil, estimateSeconds: nil)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-unest"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("t-unest"),
                    timing: .resolved(startAt: try Instant("2026-12-16T10:00:00Z"), endAt: try Instant("2026-12-16T10:30:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let snapshot = try await repo.snapshot()
        let (tasks, schedule) = snapshot.taskAndScheduleProjections()
        let unest = try XCTUnwrap(tasks.first)
        XCTAssertTrue(UnscheduledPlanningSupport.isTaskScheduled(unest, sessions: schedule.sessions, now: now))

        XCTAssertEqual(
            MultiDayTimelineCanvas.compactRange(
                try Instant("2026-12-16T13:00:00Z").date,
                try Instant("2026-12-16T14:00:00Z").date,
                compact: true,
                zone: zone
            ),
            "1–2 PM"
        )
        XCTAssertEqual(
            MultiDayTimelineCanvas.compactRange(
                try Instant("2026-12-16T11:00:00Z").date,
                try Instant("2026-12-16T13:00:00Z").date,
                compact: true,
                zone: zone
            ),
            "11 AM–1 PM"
        )

        let store = ProjectGanttStore(workspaceId: binding.workspaceId, userDefaults: nil)
        let idA = try DomainID("dep-a")
        let idB = try DomainID("dep-b")
        store.ensureDependency(taskID: idB, predecessorID: idA)
        store.ensureDependency(taskID: idB, predecessorID: idA)
        XCTAssertEqual(store.record(for: idB).dependsOnTaskIds, [idA])
    }

    func testAcceptPreviewBlocksRetainsFailedBlocksOnPartialFailureAndUndoesExactIDs() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("p-1"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "First block task", estimateSeconds: 3600)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("p-2"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Conflicting block task", estimateSeconds: 3600)
            ))
        ])

        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let start1 = try Instant("2026-12-17T09:00:00Z").date
        let end1 = try Instant("2026-12-17T10:00:00Z").date
        // Second preview intentionally overlaps first so saveWorkSession rejects it as occupied
        let start2 = try Instant("2026-12-17T09:30:00Z").date
        let end2 = try Instant("2026-12-17T10:30:00Z").date

        let preview1 = MakeTimePreviewBlock(taskID: try DomainID("p-1"), title: "First", projectID: nil, start: start1, end: end1)
        let preview2 = MakeTimePreviewBlock(taskID: try DomainID("p-2"), title: "Conflict", projectID: nil, start: start2, end: end2)
        model.setPreviewBlocks([preview1, preview2])

        let allSucceeded = await model.acceptPreviewBlocks()
        XCTAssertFalse(allSucceeded)
        // Only the failed block remains in previewBlocks
        XCTAssertEqual(model.previewBlocks.map(\.id), [preview2.id])
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)
        let createdSession = try XCTUnwrap(model.snapshot?.scheduleProjection.sessions.first)
        XCTAssertEqual(createdSession.taskId.rawValue, "p-1")

        // Acknowledge outbox create receipt so entity receives confirmedRevision 1, then verify Undo removes exact session ID
        let entry = try XCTUnwrap(model.snapshot?.outbox.first)
        let confirmedRecord = DomainRecord.session(WorkSessionRecord(
            metadata: try RecordMetadata(id: createdSession.id, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
            content: SessionContent(
                taskId: try DomainID("p-1"),
                timing: .resolved(startAt: try Instant("2026-12-17T09:00:00Z"), endAt: try Instant("2026-12-17T10:00:00Z"), timeZoneId: "UTC")
            )
        ))
        try await repo.acknowledgeOutboxReceipt(
            entryId: entry.clientEntryId,
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-accept-1"),
                mutationId: entry.request.mutationId,
                entityId: createdSession.id,
                action: .createSession,
                beforeRevision: 0,
                afterRevision: 1,
                sequence: 1
            ),
            confirmedRecord: confirmedRecord
        )
        await model.refresh()

        await model.performUndo()
        let deleteQueued = model.snapshot?.outbox.first(where: { $0.request.action == .deleteSession })
        XCTAssertEqual(deleteQueued?.request.entityId, createdSession.id)
        XCTAssertEqual(deleteQueued?.request.expectedRevision, 1)
        _ = zone
    }

    func testStaleRevisionRejectsDragMoveAndConcurrentRevisionBlocksUndo() async throws {
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let repo = InMemoryRepository(binding: binding)
        let taskID = try DomainID("drag-task")
        let sessionID = try DomainID("drag-session")
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: taskID, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Movable work", estimateSeconds: 3600)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 2, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-17T09:00:00Z"), endAt: try Instant("2026-12-17T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        // Stale revision 1 vs confirmed revision 2 must fail cleanly without saving
        let staleMoveOK = await model.saveWorkSession(
            id: sessionID,
            taskId: taskID,
            start: try Instant("2026-12-17T11:00:00Z").date,
            end: try Instant("2026-12-17T12:00:00Z").date,
            timeZoneId: "UTC",
            reviewedRevision: 1
        )
        XCTAssertFalse(staleMoveOK)

        // Fresh revision 2 succeeds, confirm receipt to rev 3, then simulate concurrent remote edit to rev 99 at 14:00
        let freshMoveOK = await model.saveWorkSession(
            id: sessionID,
            taskId: taskID,
            start: try Instant("2026-12-17T11:00:00Z").date,
            end: try Instant("2026-12-17T12:00:00Z").date,
            timeZoneId: "UTC",
            reviewedRevision: 2
        )
        XCTAssertTrue(freshMoveOK)
        let moveEntry = try XCTUnwrap(model.snapshot?.outbox.first)
        try await repo.acknowledgeOutboxReceipt(
            entryId: moveEntry.clientEntryId,
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-move-1"),
                mutationId: moveEntry.request.mutationId,
                entityId: sessionID,
                action: .updateSession,
                beforeRevision: 2,
                afterRevision: 3,
                sequence: 1
            ),
            confirmedRecord: .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 3, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-17T11:00:00Z"), endAt: try Instant("2026-12-17T12:00:00Z"), timeZoneId: "UTC")
                )
            ))
        )

        // Simulate concurrent remote revision bump after local move
        try await repo.cacheConfirmed([
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 99, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-17T14:00:00Z"), endAt: try Instant("2026-12-17T15:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])
        await model.refresh()

        // Undo must refuse to clobber remote revision 99
        await model.performUndo()
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        let preserved = model.snapshot?.scheduleProjection.sessions.first(where: { $0.id == sessionID })
        if case let .resolved(s, _, _) = preserved?.timing {
            XCTAssertEqual(s.rawValue, "2026-12-17T14:00:00Z")
        } else {
            XCTFail("Expected remote session timing to remain intact")
        }
    }

    func testScheduleLayoutMetricsHandles23And25HourDaylightSavingDays() throws {
        let nyZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let metrics = ScheduleLayoutMetrics(hourHeight: 60)

        let springDay = try PlanningDay(DateOnly("2026-03-08"), timeZone: nyZone)
        XCTAssertEqual(metrics.totalHours(for: springDay), 23)
        XCTAssertEqual(metrics.totalHeight(for: springDay), 23 * 60)
        XCTAssertEqual(metrics.hourSlices(for: springDay, zone: nyZone).count, 23)

        let fallDay = try PlanningDay(DateOnly("2026-11-01"), timeZone: nyZone)
        XCTAssertEqual(metrics.totalHours(for: fallDay), 25)
        XCTAssertEqual(metrics.totalHeight(for: fallDay), 25 * 60)
        let fallSlices = metrics.hourSlices(for: fallDay, zone: nyZone)
        XCTAssertEqual(fallSlices.count, 25)
        XCTAssertTrue(fallSlices[1].label.contains("EDT"))
        XCTAssertTrue(fallSlices[2].label.contains("EST"))

        // 11:30 PM on 25-hour day sits at 24.5h offset, never clamped to 24h
        let lateEvening = fallDay.interval.start.addingTimeInterval(24.5 * 3600.0)
        XCTAssertEqual(metrics.yOffset(for: lateEvening, on: fallDay), 24.5 * 60, accuracy: 0.5)

        // Cross-day move across spring-forward keeps 9:00 AM civil time
        let dayBefore = try PlanningDay(DateOnly("2026-03-07"), timeZone: nyZone)
        let sStart = try XCTUnwrap(dayBefore.instant(at: 9 * 60))
        let sEnd = sStart.addingTimeInterval(3600)
        let shifted = MultiDayTimelineCanvas.shiftDates(sStart, sEnd, from: dayBefore, to: springDay, zone: nyZone)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = nyZone
        XCTAssertEqual(cal.component(.hour, from: shifted.start), 9)
        XCTAssertEqual(shifted.end.timeIntervalSince(shifted.start), 3600, accuracy: 0.1)
    }

    func testOverdueSafeguardsFlagDeadlineOverrunAndRequireExplicitConfirmation() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-01T12:00:00Z")
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("over-guard"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Past deadline task", due: .date(DateOnly("2026-12-05")), estimateSeconds: 1800)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("disputed-guard"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Disputed booking task", due: .date(DateOnly("2026-12-18")), estimateSeconds: 1800)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("disputed-session"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: DomainID("disputed-guard"),
                    timing: .legacyLocalUnresolved(localDate: DateOnly("2026-12-16"), startMinute: 600, endMinute: 630, timeZoneId: nil)
                )
            ))
        ])

        let snapshot = await repo.snapshot()
        let tasks = snapshot.taskAndScheduleProjections().tasks
        let overdueTask = try XCTUnwrap(tasks.first(where: { $0.id.rawValue == "over-guard" }))

        let choice = UnscheduledPlanningSupport.singlePlacementChoice(
            for: overdueTask, in: snapshot, days: [day], zone: zone, preferences: WorkspacePlanningPreferences(), externalEvents: [], now: now
        )
        XCTAssertEqual(choice?.requiresDeadlineConfirmation, true)

        let previews = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot, tasks: tasks, days: [day], zone: zone, preferences: WorkspacePlanningPreferences(), externalEvents: [], now: now
        )
        XCTAssertEqual(previews.map(\.taskID.rawValue), ["over-guard"])
        XCTAssertTrue(previews[0].endsAfterDeadline)
    }
}
