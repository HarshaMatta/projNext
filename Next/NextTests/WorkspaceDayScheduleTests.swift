import XCTest
import NextDomain
@testable import Next

@MainActor final class WorkspaceDayScheduleTests: XCTestCase {
    private func session(_ id: String, _ start: String, _ end: String) async throws -> SessionProjection {
        let task = try DomainID("task")
        let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("schedule-fixture"))
        let repo = InMemoryRepository(binding: binding)
        let a = try Instant(start), b = try Instant(end)
        let key = try DomainID(id)
        func metadata(_ id: DomainID) -> RecordMetadata {
            RecordMetadata(id: id, workspaceId: binding.workspaceId,
                           revision: 1, createdAt: a, updatedAt: a)
        }
        try await repo.cacheConfirmed([
            .task(TaskRecord(metadata: metadata(task), content: TaskContent(title: "Booked task"))),
            .session(WorkSessionRecord(metadata: metadata(key),
                content: SessionContent(taskId: task, timing: .resolved(startAt: a, endAt: b, timeZoneId: "UTC"))))
        ])
        let snapshot = await repo.snapshot()
        return try XCTUnwrap(snapshot.scheduleProjection.sessions.first)
    }

    func testElapsedDaysDistinguishRepeatedHoursAndClipMidnight() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let spring = try PlanningDay(DateOnly("2026-03-08"), timeZone: zone)
        XCTAssertEqual(WorkspaceDayLayout(day: spring, sessions: []).hours.count, 23)

        let fall = try PlanningDay(DateOnly("2026-11-01"), timeZone: zone)
        let first = try await session("first", "2026-11-01T05:10:00Z", "2026-11-01T05:40:00Z")
        let second = try await session("second", "2026-11-01T06:10:00Z", "2026-11-01T06:40:00Z")
        let midnight = try await session("midnight", "2026-11-01T03:30:00Z", "2026-11-01T04:15:00Z")
        let layout = WorkspaceDayLayout(day: fall, sessions: [second, first, midnight])
        XCTAssertEqual(layout.hours.count, 25)
        XCTAssertEqual(layout.blocks.map(\.id), [midnight.id, first.id, second.id])
        XCTAssertEqual(layout.blocks[1].interval.start.distance(to: layout.blocks[2].interval.start), 3600)
        XCTAssertEqual(layout.blocks[0].interval.duration, 900)
        XCTAssertTrue(layout.blocks[0].clippedStart)
        let previous = try PlanningDay(DateOnly("2026-10-31"), timeZone: zone)
        let laterBlock = try XCTUnwrap(WorkspaceDayLayout(day: previous, sessions: [midnight]).blocks.first)
        XCTAssertEqual(laterBlock.id, midnight.id)
        XCTAssertTrue(laterBlock.clippedEnd)
    }

    func testOverlapLanesReuseAdjacentSpaceAndBeyondDayEndsAreExcluded() async throws {
        let day = try PlanningDay(DateOnly("2026-12-15"), timeZone: .gmt)
        let short = try await session("short", "2026-12-15T10:10:00Z", "2026-12-15T10:30:00Z")
        let long = try await session("long", "2026-12-15T10:00:00Z", "2026-12-15T11:00:00Z")
        let adjacent = try await session("next", "2026-12-15T10:30:00Z", "2026-12-15T12:00:00Z")
        let tomorrow = try await session("tomorrow", "2026-12-16T00:00:00Z", "2026-12-16T01:00:00Z")
        let layout = WorkspaceDayLayout(day: day, sessions: [short, tomorrow, adjacent, long])
        XCTAssertEqual(layout.blocks.map(\.id), [long.id, short.id, adjacent.id])
        XCTAssertEqual(layout.blocks.map(\.lane), [0, 1, 1])
        XCTAssertEqual(layout.laneCount, 2)
        let original = layout.blocks[0].interval
        let moved = WorkspaceDayLayout.adjusted(start: original.start, end: original.end, shift: 900, edge: .body)
        XCTAssertEqual(moved?.duration, original.duration)
        XCTAssertEqual(moved?.start, original.start.addingTimeInterval(900))
        XCTAssertNil(WorkspaceDayLayout.adjusted(start: original.start, end: original.end, shift: 3600, edge: .start))
    }
}
