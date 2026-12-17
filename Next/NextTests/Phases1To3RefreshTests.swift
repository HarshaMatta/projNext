import NextDomain
import NextStorage
import SwiftUI
import XCTest
@testable import Next

@MainActor
final class Phases1To3RefreshTests: XCTestCase {
    private let binding = WorkspaceBinding(subject: UUID(), workspaceId: try! DomainID("ui-refresh-test"))

    func testPlanningPreferencesRequireExplicitAppleCalendarOptInByDefault() {
        let prefs = WorkspacePlanningPreferences()
        XCTAssertFalse(prefs.externalCalendar)
    }

    func testWorkspaceUndoControllerRegistersAndReversesAction() async {
        let controller = WorkspaceUndoController()
        var reversed = false
        controller.register(label: "Scheduled session") {
            reversed = true
            return true
        }
        XCTAssertTrue(controller.canUndo)
        XCTAssertEqual(controller.toastMessage, "Scheduled session")

        await controller.performUndo()
        XCTAssertTrue(reversed)
        XCTAssertFalse(controller.canUndo)
        XCTAssertNil(controller.toastMessage)
    }

    func testTaskRowsFormatCleanMetadataWithoutJargon() async throws {
        let fixed = try Instant("2026-12-16T12:00:00Z")
        let overdueMeta = try RecordMetadata(id: DomainID("t-overdue"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed)
        let futureMeta = try RecordMetadata(id: DomainID("t-future"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed)
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: overdueMeta,
                content: TaskContent(title: "Overdue item", due: .date(DateOnly("2020-01-05")), priority: .p1, estimateSeconds: 5400)
            )),
            .task(TaskRecord(
                metadata: futureMeta,
                content: TaskContent(title: "Future item", due: .date(DateOnly("2099-03-10")), priority: .p3, estimateSeconds: 2700)
            )),
        ])

        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let overdueRow = try XCTUnwrap(model.taskRows.first { $0.id.rawValue == "t-overdue" })
        XCTAssertEqual(overdueRow.effort, "1h 30m")
        XCTAssertFalse(overdueRow.effort?.contains("estimated") ?? false)
        XCTAssertFalse(overdueRow.deadline?.hasPrefix("Due ") ?? false)
        XCTAssertTrue(overdueRow.isOverdue)

        let futureRow = try XCTUnwrap(model.taskRows.first { $0.id.rawValue == "t-future" })
        XCTAssertEqual(futureRow.effort, "45m")
        XCTAssertFalse(futureRow.isOverdue)
    }

    func testScheduleLayoutMetricsClampAndSnapDeterministically() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let metrics = ScheduleLayoutMetrics(hourHeight: 60, timeGutterWidth: 48, snapIntervalMinutes: 15)

        let nineAM = day.interval.start.addingTimeInterval(9 * 3600)
        let tenThirtyAM = day.interval.start.addingTimeInterval(10.5 * 3600)

        XCTAssertEqual(metrics.yOffset(for: nineAM, on: day), 540, accuracy: 0.1)
        XCTAssertEqual(metrics.height(start: nineAM, end: tenThirtyAM, on: day), 90, accuracy: 0.1)

        // Clamping beyond midnight and negative/NaN bounds
        XCTAssertEqual(metrics.yOffset(for: day.interval.start.addingTimeInterval(-3600), on: day), 0, accuracy: 0.1)
        XCTAssertEqual(metrics.yOffset(for: day.interval.end.addingTimeInterval(3600), on: day), metrics.totalHeight, accuracy: 0.1)
        XCTAssertEqual(metrics.snappedMinute(forY: .nan), 0)
        XCTAssertEqual(metrics.snappedMinute(forY: 547), 540)
        XCTAssertEqual(metrics.snappedMinute(forY: 556), 555)
        XCTAssertEqual(metrics.snappedDeltaMinutes(forTranslationY: 31), 30)
    }

    func testTimelineColumnSessionLayoutAssignsAndReusesLanes() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = try PlanningDay(DateOnly("2026-12-16"), timeZone: zone)
        let repo = InMemoryRepository(binding: binding)
        let created = try Instant("2026-12-16T00:00:00Z")
        func meta(_ id: String) throws -> RecordMetadata {
            try RecordMetadata(id: DomainID(id), workspaceId: binding.workspaceId, revision: 1, createdAt: created, updatedAt: created)
        }
        try await repo.cacheConfirmed([
            .task(TaskRecord(metadata: meta("t1"), content: TaskContent(title: "Task 1"))),
            .session(WorkSessionRecord(
                metadata: meta("s1"),
                content: SessionContent(taskId: try DomainID("t1"), timing: .resolved(startAt: try Instant("2026-12-16T09:00:00Z"), endAt: try Instant("2026-12-16T10:00:00Z"), timeZoneId: "UTC"))
            )),
            .session(WorkSessionRecord(
                metadata: meta("s2"),
                content: SessionContent(taskId: try DomainID("t1"), timing: .resolved(startAt: try Instant("2026-12-16T09:15:00Z"), endAt: try Instant("2026-12-16T09:45:00Z"), timeZoneId: "UTC"))
            )),
            .session(WorkSessionRecord(
                metadata: meta("s3"),
                content: SessionContent(taskId: try DomainID("t1"), timing: .resolved(startAt: try Instant("2026-12-16T09:45:00Z"), endAt: try Instant("2026-12-16T11:00:00Z"), timeZoneId: "UTC"))
            )),
        ])

        let snapshot = await repo.snapshot()
        let layout = TimelineColumnSessionLayout(day: day, sessions: snapshot.scheduleProjection.sessions)
        XCTAssertEqual(layout.blocks.map(\.id.rawValue), ["s1", "s2", "s3"])
        XCTAssertEqual(layout.blocks.map(\.lane), [0, 1, 1])
        XCTAssertEqual(layout.blocks.first?.totalLanes, 2)
    }

    func testAcceptAndDiscardMakeTimePreviewBlocks() async throws {
        let fixed = try Instant("2026-12-16T08:00:00Z")
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed([
            .task(TaskRecord(
                metadata: RecordMetadata(id: DomainID("task-a"), workspaceId: binding.workspaceId, revision: 1, createdAt: fixed, updatedAt: fixed),
                content: TaskContent(title: "Plan week", estimateSeconds: 3600)
            ))
        ])

        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let start = try Instant("2099-01-05T10:00:00Z").date
        let end = try Instant("2099-01-05T11:00:00Z").date
        model.previewBlocks = [
            MakeTimePreviewBlock(taskID: try DomainID("task-a"), title: "Plan week", projectID: nil, start: start, end: end)
        ]
        model.discardPreviewBlocks()
        XCTAssertTrue(model.previewBlocks.isEmpty)

        model.previewBlocks = [
            MakeTimePreviewBlock(taskID: try DomainID("task-a"), title: "Plan week", projectID: nil, start: start, end: end)
        ]
        let accepted = await model.acceptPreviewBlocks()
        XCTAssertTrue(accepted)
        XCTAssertTrue(model.previewBlocks.isEmpty)
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)
        XCTAssertTrue(model.undoController.canUndo)
    }
}
