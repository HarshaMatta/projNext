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

    func testFailedAsyncDropMoveAndResizePreserveOriginalSessionAndSurfaceError() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let day = try PlanningDay(DateOnly("2026-12-17"), timeZone: zone)
        let base = InMemoryRepository(binding: binding)
        let taskID = try DomainID("async-fail-task")
        let sessionID = try DomainID("async-fail-session")
        try await base.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: taskID, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Async guarded task", estimateSeconds: 3600)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 2, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-17T09:00:00Z"), endAt: try Instant("2026-12-17T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])

        let failingRepo = ControllableFailureWriteRepository(base: base, failNextStages: 3)
        let model = RepositoryWorkspaceModel(repository: failingRepo)
        await model.refresh()

        let dropOutcome = await model.dropTaskOutcome(
            rawTaskID: taskID.rawValue,
            on: day,
            start: try Instant("2026-12-17T13:00:00Z").date,
            zone: zone
        )
        guard case .failed = dropOutcome else {
            return XCTFail("Expected dropTaskOutcome to return .failed on write error")
        }
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)

        let moveOK = await model.saveWorkSession(
            id: sessionID,
            taskId: taskID,
            start: try Instant("2026-12-17T14:00:00Z").date,
            end: try Instant("2026-12-17T15:00:00Z").date,
            timeZoneId: "UTC",
            reviewedRevision: 2
        )
        XCTAssertFalse(moveOK)
        XCTAssertNotNil(model.errorMessage)

        let resizeOK = await model.saveWorkSession(
            id: sessionID,
            taskId: taskID,
            start: try Instant("2026-12-17T09:00:00Z").date,
            end: try Instant("2026-12-17T11:30:00Z").date,
            timeZoneId: "UTC",
            reviewedRevision: 2
        )
        XCTAssertFalse(resizeOK)
        XCTAssertNotNil(model.errorMessage)

        let preserved = try XCTUnwrap(model.snapshot?.scheduleProjection.sessions.first(where: { $0.id == sessionID }))
        if case let .resolved(s, e, _) = preserved.timing {
            XCTAssertEqual(s.rawValue, "2026-12-17T09:00:00Z")
            XCTAssertEqual(e.rawValue, "2026-12-17T10:00:00Z")
        } else {
            XCTFail("Expected original session timing to remain unchanged")
        }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
    }

    func testPartialAutoPlanRepositoryFailureRetainsFailedPreviewAndEnforcesDeadlineReview() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let base = InMemoryRepository(binding: binding)
        try await base.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("ap-ok"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "First fits", due: .date(DateOnly("2026-12-16")), estimateSeconds: 1800)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("ap-fail"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Second fails write", estimateSeconds: 1800)
            ))
        ])

        let controlled = ControllableFailureWriteRepository(base: base, failStageIndices: [2])
        let model = RepositoryWorkspaceModel(repository: controlled)
        await model.refresh()

        let b1 = MakeTimePreviewBlock(
            taskID: try DomainID("ap-ok"),
            title: "First fits",
            projectID: nil,
            start: try Instant("2026-12-17T09:00:00Z").date,
            end: try Instant("2026-12-17T09:30:00Z").date,
            endsAfterDeadline: true
        )
        let b2 = MakeTimePreviewBlock(
            taskID: try DomainID("ap-fail"),
            title: "Second fails write",
            projectID: nil,
            start: try Instant("2026-12-17T10:00:00Z").date,
            end: try Instant("2026-12-17T10:30:00Z").date,
            endsAfterDeadline: false
        )
        model.setPreviewBlocks([b1, b2])

        let allSucceeded = await model.acceptPreviewBlocks()
        XCTAssertFalse(allSucceeded)
        XCTAssertEqual(model.previewBlocks.map(\.id), [b2.id])
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.first?.taskId.rawValue, "ap-ok")

        // Also confirm overdue single-tap Place requires explicit deadline confirmation rather than writing directly
        let day = try PlanningDay(DateOnly("2026-12-17"), timeZone: zone)
        let overdueTask = try XCTUnwrap(model.tasks.first(where: { $0.id.rawValue == "ap-ok" }))
        let placement = await model.placeUnscheduledTaskOutcome(overdueTask, days: [day], zone: zone, externalEvents: [])
        guard case .needsConfirmation = placement else {
            return XCTFail("Expected overdue Place to require explicit deadline confirmation")
        }
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
    }

    func testExactSessionIdentityDuringUpdateAndDeleteUndo() async throws {
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let repo = InMemoryRepository(binding: binding)
        let taskID = try DomainID("undo-task")
        let sessionID = try DomainID("undo-session")
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: taskID, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Undo identity task", estimateSeconds: 3600)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 4, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-18T09:00:00Z"), endAt: try Instant("2026-12-18T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let layout = TimelineColumnSessionLayout(
            day: try PlanningDay(DateOnly("2026-12-18"), timeZone: XCTUnwrap(TimeZone(identifier: "UTC"))),
            sessions: model.snapshot?.scheduleProjection.sessions ?? [],
            revisionsByID: [sessionID: 4]
        )
        XCTAssertEqual(layout.blocks.first?.revision, 4)

        let moved = await model.saveWorkSession(
            id: sessionID,
            taskId: taskID,
            start: try Instant("2026-12-18T11:00:00Z").date,
            end: try Instant("2026-12-18T12:00:00Z").date,
            timeZoneId: "UTC",
            reviewedRevision: layout.blocks.first?.revision
        )
        XCTAssertTrue(moved)
        let moveOutbox = try XCTUnwrap(model.snapshot?.outbox.first)
        try await repo.acknowledgeOutboxReceipt(
            entryId: moveOutbox.clientEntryId,
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-undo-upd"),
                mutationId: moveOutbox.request.mutationId,
                entityId: sessionID,
                action: .updateSession,
                beforeRevision: 4,
                afterRevision: 5,
                sequence: 1
            ),
            confirmedRecord: .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 5, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-18T11:00:00Z"), endAt: try Instant("2026-12-18T12:00:00Z"), timeZoneId: "UTC")
                )
            ))
        )
        await model.refresh()

        await model.performUndo()
        let revertOutbox = try XCTUnwrap(model.snapshot?.outbox.first)
        XCTAssertEqual(revertOutbox.request.action, .updateSession)
        XCTAssertEqual(revertOutbox.request.entityId, sessionID)
        XCTAssertEqual(revertOutbox.request.expectedRevision, 5)
        try await repo.acknowledgeOutboxReceipt(
            entryId: revertOutbox.clientEntryId,
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-undo-rev"),
                mutationId: revertOutbox.request.mutationId,
                entityId: sessionID,
                action: .updateSession,
                beforeRevision: 5,
                afterRevision: 6,
                sequence: 2
            ),
            confirmedRecord: .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 6, createdAt: fixed, updatedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-18T09:00:00Z"), endAt: try Instant("2026-12-18T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        )
        await model.refresh()

        let deleted = await model.deleteWorkSession(id: sessionID, reviewedRevision: 6)
        XCTAssertTrue(deleted)
        let delOutbox = try XCTUnwrap(model.snapshot?.outbox.first)
        try await repo.acknowledgeOutboxReceipt(
            entryId: delOutbox.clientEntryId,
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-undo-del"),
                mutationId: delOutbox.request.mutationId,
                entityId: sessionID,
                action: .deleteSession,
                beforeRevision: 6,
                afterRevision: 7,
                sequence: 3
            ),
            confirmedRecord: .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: sessionID, workspaceId: binding.workspaceId, revision: 7, createdAt: fixed, updatedAt: fixed, deletedAt: fixed),
                content: SessionContent(
                    taskId: taskID,
                    timing: .resolved(startAt: try Instant("2026-12-18T09:00:00Z"), endAt: try Instant("2026-12-18T10:00:00Z"), timeZoneId: "UTC")
                )
            ))
        )
        await model.refresh()
        XCTAssertTrue(model.snapshot?.scheduleProjection.sessions.isEmpty == true)

        await model.performUndo()
        let recreateOutbox = try XCTUnwrap(model.snapshot?.outbox.first)
        XCTAssertEqual(recreateOutbox.request.action, .createSession)
        let restored = try XCTUnwrap(model.snapshot?.scheduleProjection.sessions.first)
        XCTAssertEqual(restored.taskId, taskID)
        if case let .resolved(s, e, _) = restored.timing {
            XCTAssertEqual(s.rawValue, "2026-12-18T09:00:00Z")
            XCTAssertEqual(e.rawValue, "2026-12-18T10:00:00Z")
        } else {
            XCTFail("Expected restored session timing")
        }
    }

    func testAppleCalendarOptInAndPermissionRevocationGuardScheduling() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let repo = InMemoryRepository(binding: binding)
        let taskID = try DomainID("cal-task")
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: taskID, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Calendar gated task", due: .date(DateOnly("2026-12-18")), estimateSeconds: 3600)
            ))
        ])

        var calendarBusy: [DateInterval]? = nil
        let model = RepositoryWorkspaceModel(repository: repo, calendarBusy: { _ in calendarBusy })
        await model.refresh()
        let snapshot = try XCTUnwrap(model.snapshot)
        let task = try XCTUnwrap(snapshot.taskProjections.first)
        let busyEvent = ExternalCalendarEvent(
            id: "cal-busy",
            title: "Board sync",
            start: try Instant("2026-12-16T09:00:00Z").date,
            end: try Instant("2026-12-16T10:00:00Z").date
        )

        // When opted out or OS permission is revoked (calendarChecked == false), review.checkedCalendar must remain false
        let previewsDenied = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot,
            tasks: [task],
            days: [day],
            zone: zone,
            preferences: WorkspacePlanningPreferences(),
            externalEvents: [busyEvent],
            calendarChecked: false,
            now: now
        )
        XCTAssertEqual(previewsDenied.first?.review?.checkedCalendar, false)

        // When calendarChecked == true was staged, revoking OS permission (calendarBusy == nil) must block saveWorkSession
        let previewsChecked = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot,
            tasks: [task],
            days: [day],
            zone: zone,
            preferences: WorkspacePlanningPreferences(),
            externalEvents: [busyEvent],
            calendarChecked: true,
            now: now
        )
        let checkedBlock = try XCTUnwrap(previewsChecked.first)
        XCTAssertEqual(checkedBlock.review?.checkedCalendar, true)

        var prefs = WorkspacePlanningPreferences()
        prefs.externalCalendar = true
        model.planningPreferences = prefs
        calendarBusy = nil // Revoked permission
        let savedWhenRevoked = await model.saveWorkSession(
            id: nil,
            taskId: taskID,
            start: checkedBlock.start,
            end: checkedBlock.end,
            timeZoneId: "UTC",
            reviewedRevision: nil,
            review: checkedBlock.review
        )
        XCTAssertFalse(savedWhenRevoked)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
    }

    func testDSTSnappedInstantsAndMidnightCrossingSessionClipping() async throws {
        let nyZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let metrics = ScheduleLayoutMetrics(hourHeight: 60)

        // 23-hour spring-forward day (2026-03-08)
        let springDay = try PlanningDay(DateOnly("2026-03-08"), timeZone: nyZone)
        let spring3AM = metrics.snappedInstant(forY: 2.0 * 60.0, on: springDay) // 2 elapsed hours from midnight = 3:00 AM EDT
        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = nyZone
        XCTAssertEqual(nyCal.component(.hour, from: spring3AM), 3)

        // 25-hour fall-back day (2026-11-01): 1.0h elapsed = 1:00 AM EDT, 2.0h elapsed = 1:00 AM EST, 24.5h elapsed = 11:30 PM EST
        let fallDay = try PlanningDay(DateOnly("2026-11-01"), timeZone: nyZone)
        let firstOneAM = metrics.snappedInstant(forY: 1.0 * 60.0, on: fallDay)
        let secondOneAM = metrics.snappedInstant(forY: 2.0 * 60.0, on: fallDay)
        XCTAssertEqual(secondOneAM.timeIntervalSince(firstOneAM), 3600, accuracy: 0.1)
        let fallLate = metrics.snappedInstant(forY: 24.5 * 60.0, on: fallDay)
        XCTAssertEqual(nyCal.component(.hour, from: fallLate), 23)
        XCTAssertEqual(nyCal.component(.minute, from: fallLate), 30)

        // Midnight crossing session clipping across consecutive UTC days
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day1 = try PlanningDay(DateOnly("2026-12-16"), timeZone: utc)
        let day2 = try PlanningDay(DateOnly("2026-12-17"), timeZone: utc)
        let created = try Instant("2026-12-16T00:00:00Z")
        let midnightRepo = InMemoryRepository(binding: binding)
        try await midnightRepo.cacheConfirmed([
            .task(TaskRecord(
                metadata: try RecordMetadata(id: DomainID("t-midnight"), workspaceId: binding.workspaceId, revision: 1, createdAt: created, updatedAt: created),
                content: TaskContent(title: "Midnight Crossing", due: nil, estimateSeconds: 7200)
            )),
            .session(WorkSessionRecord(
                metadata: try RecordMetadata(id: DomainID("s-midnight"), workspaceId: binding.workspaceId, revision: 1, createdAt: created, updatedAt: created),
                content: SessionContent(
                    taskId: DomainID("t-midnight"),
                    timing: .resolved(startAt: try Instant("2026-12-16T23:00:00Z"), endAt: try Instant("2026-12-17T01:00:00Z"), timeZoneId: "UTC")
                )
            ))
        ])
        let snapshot = try await midnightRepo.snapshot()
        let midnightSession = try XCTUnwrap(snapshot.scheduleProjection.sessions.first { $0.id.rawValue == "s-midnight" })
        let layout1 = TimelineColumnSessionLayout(day: day1, sessions: [midnightSession], revisionsByID: [midnightSession.id: 1])
        let b1 = try XCTUnwrap(layout1.blocks.first)
        XCTAssertFalse(b1.clippedStart)
        XCTAssertTrue(b1.clippedEnd)
        XCTAssertEqual(b1.end, day1.interval.end)
        XCTAssertEqual(metrics.yOffset(for: b1.start, on: day1), 23 * 60, accuracy: 0.5)
        XCTAssertEqual(metrics.height(start: b1.start, end: b1.end, on: day1), 60, accuracy: 0.5)

        let layout2 = TimelineColumnSessionLayout(day: day2, sessions: [midnightSession], revisionsByID: [midnightSession.id: 1])
        let b2 = try XCTUnwrap(layout2.blocks.first)
        XCTAssertTrue(b2.clippedStart)
        XCTAssertFalse(b2.clippedEnd)
        XCTAssertEqual(b2.start, day2.interval.start)
        XCTAssertEqual(metrics.yOffset(for: b2.start, on: day2), 0, accuracy: 0.5)
        XCTAssertEqual(metrics.height(start: b2.start, end: b2.end, on: day2), 60, accuracy: 0.5)
    }

    func testProjectGanttStoreNamespacesBySubjectAndMigratesLegacyOnlyWhenUnambiguous() throws {
        let suiteName = "gantt-isolation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let wsID = try DomainID("shared-ws")
        let subjectA = UUID()
        let subjectB = UUID()
        let taskID = try DomainID("gantt-task-1")
        let d1 = try DateOnly("2026-12-18")
        let d2 = try DateOnly("2026-12-20")

        // 1. Account isolation on same workspaceId
        let storeA = ProjectGanttStore(subject: subjectA, workspaceId: wsID, userDefaults: defaults, accountStorageRoot: nil)
        storeA.setSpan(taskID: taskID, start: d1, end: d2)
        storeA.ensureDependency(taskID: taskID, predecessorID: try DomainID("gantt-task-0"))

        let storeB = ProjectGanttStore(subject: subjectB, workspaceId: wsID, userDefaults: defaults, accountStorageRoot: nil)
        XCTAssertNil(storeB.record(for: taskID).start)
        XCTAssertTrue(storeB.record(for: taskID).dependsOnTaskIds.isEmpty)

        // 2. Ambiguous legacy key with 2 subjects on same workspaceId must NOT migrate to either
        let suite2Name = "gantt-legacy-ambig-" + UUID().uuidString
        let defaults2 = try XCTUnwrap(UserDefaults(suiteName: suite2Name))
        defer { defaults2.removePersistentDomain(forName: suite2Name) }
        let legacyKey = "next.v2.gantt." + wsID.rawValue
        let legacyPayload = try JSONEncoder().encode([taskID.rawValue: GanttTaskSpanRecord(start: d1, end: d2, dependsOnTaskIds: [])])
        defaults2.set(legacyPayload, forKey: legacyKey)
        defaults2.set(Data([1]), forKey: "next.workspace.planning." + subjectA.uuidString + "." + wsID.rawValue)
        defaults2.set(Data([1]), forKey: "next.workspace.planning." + subjectB.uuidString + "." + wsID.rawValue)

        let ambigA = ProjectGanttStore(subject: subjectA, workspaceId: wsID, userDefaults: defaults2, accountStorageRoot: nil)
        XCTAssertNil(ambigA.record(for: taskID).start)
        XCTAssertNotNil(defaults2.data(forKey: legacyKey))

        // 3. Unambiguous single owner migrates legacy key and removes legacy un-namespaced entry
        let suite3Name = "gantt-legacy-single-" + UUID().uuidString
        let defaults3 = try XCTUnwrap(UserDefaults(suiteName: suite3Name))
        defer { defaults3.removePersistentDomain(forName: suite3Name) }
        defaults3.set(legacyPayload, forKey: legacyKey)
        defaults3.set(Data([1]), forKey: "next.workspace.planning." + subjectA.uuidString + "." + wsID.rawValue)

        let soleA = ProjectGanttStore(subject: subjectA, workspaceId: wsID, userDefaults: defaults3, accountStorageRoot: nil)
        XCTAssertEqual(soleA.record(for: taskID).start, d1)
        XCTAssertEqual(soleA.record(for: taskID).end, d2)
        XCTAssertNil(defaults3.data(forKey: legacyKey))
    }

    func testProjectWorkspaceRequiresExplicitTicketSelectionOnEmptySlotTap() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try Instant("2026-12-16T08:00:00Z").date
        let fixed = try Instant("2026-12-15T12:00:00Z")
        let projectID = try DomainID("proj-explicit")
        let t1 = try DomainID("ticket-1")
        let t2 = try DomainID("ticket-2")
        let tDone = try DomainID("ticket-done")

        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .project(ProjectRecord(
                metadata: try RecordMetadata(id: projectID, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: ProjectContent(title: "Explicit Project", notesMarkdown: "")
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: t1, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "First ticket", projectId: projectID, estimateSeconds: 1800)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: t2, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Second ticket", projectId: projectID, estimateSeconds: 3600)
            )),
            .task(TaskRecord(
                metadata: try RecordMetadata(id: tDone, workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Done ticket", projectId: projectID, status: .completed)
            )),
        ])

        let snapshot = await repo.snapshot()
        let (tasks, schedule) = snapshot.taskAndScheduleProjections()
        let project = try XCTUnwrap(snapshot.projectProjections.first)
        let work = ProjectWorkProjection(project: project, tasks: tasks, sessions: schedule.sessions, now: now, zone: zone)
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let slotStart = try Instant("2026-12-16T10:00:00Z").date
        let eligible = Set([t1, t2])

        // 1. No selected ticket must prompt chooseTicket, never implicitly pick t1
        XCTAssertEqual(
            ProjectWorkspace.emptySlotTapOutcome(
                selectedTaskID: nil,
                day: day,
                slotStart: slotStart,
                tickets: work.tickets,
                eligibleTaskIDs: eligible,
                canScheduleSessions: true,
                in: snapshot,
                now: now
            ),
            .chooseTicket(start: slotStart, dayEnd: day.interval.end)
        )

        // 2. Explicit selection of t2 targets t2 directly with its default duration
        XCTAssertEqual(
            ProjectWorkspace.emptySlotTapOutcome(
                selectedTaskID: t2,
                day: day,
                slotStart: slotStart,
                tickets: work.tickets,
                eligibleTaskIDs: eligible,
                canScheduleSessions: true,
                in: snapshot,
                now: now
            ),
            .edit(taskID: t2, start: slotStart, end: slotStart.addingTimeInterval(3600))
        )

        // 3. Completed/ineligible selection falls back to chooseTicket rather than implicit first open task
        XCTAssertEqual(
            ProjectWorkspace.emptySlotTapOutcome(
                selectedTaskID: tDone,
                day: day,
                slotStart: slotStart,
                tickets: work.tickets,
                eligibleTaskIDs: eligible,
                canScheduleSessions: true,
                in: snapshot,
                now: now
            ),
            .chooseTicket(start: slotStart, dayEnd: day.interval.end)
        )
    }
}

private actor ControllableFailureWriteRepository: ValidatedWriteRepository {
    private let base: InMemoryRepository
    private var stageCount = 0
    private var failStageIndices: Set<Int>
    private var remainingFailures: Int

    init(base: InMemoryRepository, failNextStages: Int = 0, failStageIndices: Set<Int> = []) {
        self.base = base
        self.remainingFailures = failNextStages
        self.failStageIndices = failStageIndices
    }

    private func maybeFail() throws {
        stageCount += 1
        if remainingFailures > 0 {
            remainingFailures -= 1
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "Simulated async write failure"])
        }
        if failStageIndices.contains(stageCount) {
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "Simulated partial write failure"])
        }
    }

    func snapshot() async throws -> RepositorySnapshot { await base.snapshot() }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try maybeFail()
        return try await base.stage(request, entryId: entryId, createdAt: createdAt)
    }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, validating check: @escaping @Sendable (RepositorySnapshot) throws -> Void) async throws -> OutboxItem {
        try maybeFail()
        return try await base.stage(request, entryId: entryId, createdAt: createdAt, validating: check)
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
    func fetchSyncState() async throws -> SyncCursorState { try await base.fetchSyncState() }
    func saveSyncCursor(_ cursor: String, acquiredAt: Instant) async throws { try await base.saveSyncCursor(cursor, acquiredAt: acquiredAt) }
    func recordSyncAttempt(at: Instant, success: Bool) async throws { try await base.recordSyncAttempt(at: at, success: success) }
    func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) async throws {
        try await base.acknowledgeOutboxReceipt(entryId: entryId, receipt: receipt, confirmedRecord: confirmedRecord)
    }
    func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) async throws {
        try await base.resetToSnapshot(records: records, resumeCursor: resumeCursor, acquiredAt: acquiredAt)
    }
    func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try maybeFail()
        return try await base.createSession(taskId: taskId, timing: timing, sessionId: sessionId, entryId: entryId, createdAt: createdAt)
    }
    func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try maybeFail()
        return try await base.updateSession(sessionId: sessionId, timing: timing, entryId: entryId, createdAt: createdAt)
    }
    func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try maybeFail()
        return try await base.deleteSession(sessionId: sessionId, entryId: entryId, createdAt: createdAt)
    }
    func completeRecurringTask(taskId: DomainID, completedAt: Instant, nextTaskId: DomainID, ruleParameters: RecurrenceRuleParameters?, completeEntryId: DomainID, createEntryId: DomainID, createdAt: Instant) async throws -> RecurrenceNextResult {
        try maybeFail()
        return try await base.completeRecurringTask(taskId: taskId, completedAt: completedAt, nextTaskId: nextTaskId, ruleParameters: ruleParameters, completeEntryId: completeEntryId, createEntryId: createEntryId, createdAt: createdAt)
    }

    func fetchProposals(status: ProposalStatus?) async throws -> [ProposalRecord] {
        try await base.fetchProposals(status: status)
    }

    func recordProposal(_ proposal: ProposalRecord) async throws {
        try maybeFail()
        try await base.recordProposal(proposal)
    }

    func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) async throws -> MutationReceipt {
        try maybeFail()
        return try await base.decideProposal(id: id, decision: decision, mutationId: mutationId)
    }

    func fetchConnectionSummaries() async throws -> [ConnectionSummary] {
        try await base.fetchConnectionSummaries()
    }

    func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) async throws {
        try maybeFail()
        try await base.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
    }

    @discardableResult
    func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try maybeFail()
        return try await base.resolveDeadlineConflict(taskId: taskId, chosenDeadline: chosenDeadline, expectedRevision: expectedRevision, mutationId: mutationId, entryId: entryId, createdAt: createdAt)
    }
}
