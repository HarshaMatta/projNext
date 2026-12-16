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
}
