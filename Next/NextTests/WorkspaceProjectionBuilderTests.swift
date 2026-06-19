import XCTest
@testable import Next

@MainActor
final class WorkspaceProjectionBuilderTests: XCTestCase {
    func testBuildGroupsSortsAndIndexesWorkspaceState() throws {
        let rootURL = try makeTemporaryDirectory()
        let generalURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectURL = rootURL.appendingPathComponent("Alpha.tasks.md")
        let calendar = fixedCalendar()
        let builder = WorkspaceProjectionBuilder(
            calendarProvider: FixedCalendarProvider(calendar: calendar),
            dateProvider: FixedDateProvider(now: fixedDate(calendar: calendar))
        )

        let backlog = try makeTask(
            rawLine: "- [ ] Backlog task [status: active]",
            fileURL: generalURL,
            lineNumber: 0
        )
        let dated = try makeTask(
            rawLine: "- [ ] Dated task [status: active] [date: 2026-06-14]",
            fileURL: generalURL,
            lineNumber: 1
        )
        let scheduled = try makeTask(
            rawLine: "- [ ] Scheduled task [status: scheduled] [date: 2026-06-14] [time: 09:30-10:00]",
            fileURL: projectURL,
            lineNumber: 0,
            projectTitle: "Alpha"
        )
        let completed = try makeTask(
            rawLine: "- [x] Completed task [status: completed] [date: 2026-06-14]",
            fileURL: generalURL,
            lineNumber: 2
        )

        let projection = builder.build(from: [scheduled, completed, dated, backlog])

        XCTAssertEqual(projection.projectTaskGroups.map(\.title), ["General", "Alpha"])
        XCTAssertEqual(projection.projectTaskGroups.first?.tasks.map(\.displayDescription), [
            "Backlog task",
            "Dated task",
            "Completed task"
        ])
        XCTAssertEqual(projection.scheduledBlocksByDate["2026-06-14"]?.map(\.id), [scheduled.id])
        XCTAssertEqual(projection.scheduledBlocksByDate["2026-06-14"]?.first?.interval.rawValue, "09:30-10:00")
        XCTAssertEqual(projection.stagingTasksByDateIndex["2026-06-14"]?.map(\.id), [dated.id])
        XCTAssertEqual(projection.stagingBacklogTasks.map(\.id), [backlog.id])
        XCTAssertFalse(
            projection.cachedStagingGroups.flatMap(\.tasks).contains { $0.id == completed.id },
            "Completed tasks should remain in project groups but stay out of staging."
        )
    }

    func testDefaultVisibleDatesUseInjectedCalendarAndClock() {
        let calendar = fixedCalendar()
        let builder = WorkspaceProjectionBuilder(
            calendarProvider: FixedCalendarProvider(calendar: calendar),
            dateProvider: FixedDateProvider(now: fixedDate(calendar: calendar))
        )

        XCTAssertEqual(builder.defaultStagingVisibleDates(), [
            "2026-06-14",
            "2026-06-15",
            "2026-06-16"
        ])
    }

    private func fixedCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func fixedDate(calendar: Calendar) -> Date {
        DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: 2026,
            month: 6,
            day: 14,
            hour: 12
        ).date!
    }
}
