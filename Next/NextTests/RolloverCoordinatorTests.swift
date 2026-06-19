import XCTest
@testable import Next

final class RolloverCoordinatorTests: XCTestCase {
    func testMidnightBoundaryRollsIncompleteTaskToNewDay() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
        let now = try date(year: 2026, month: 6, day: 15, hour: 0, minute: 0, second: 1, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] Carry forward [status: active] [date: 2026-06-14]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        let mutation = try XCTUnwrap(coordinator.pendingMutation(for: task))

        XCTAssertTrue(mutation.updatedLine.contains("[date: 2026-06-15]"))
        XCTAssertTrue(mutation.updatedLine.contains("[rolled: 1]"))
    }

    func testMultiDayJumpRollsOnceToTodayWithoutCloning() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let now = try date(year: 2026, month: 6, day: 14, hour: 9, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] Weekend task [status: active] [date: 2026-06-11]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        let mutation = try XCTUnwrap(coordinator.pendingMutation(for: task))

        XCTAssertTrue(mutation.updatedLine.contains("[date: 2026-06-14]"))
        XCTAssertTrue(mutation.updatedLine.contains("[rolled: 3]"))
    }

    func testCompletedTaskDoesNotRoll() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let now = try date(year: 2026, month: 6, day: 14, hour: 9, calendar: calendar)
        let task = try makeTask(rawLine: "- [x] Done [status: completed] [date: 2026-06-11]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        XCTAssertNil(coordinator.pendingMutation(for: task))
    }

    func testBooleanRolledCompatibilityUpgradesToCount() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let now = try date(year: 2026, month: 6, day: 15, hour: 9, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] Already rolled [status: active] [date: 2026-06-14] [rolled: true]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        let mutation = try XCTUnwrap(coordinator.pendingMutation(for: task))

        XCTAssertTrue(mutation.updatedLine.contains("[date: 2026-06-15]"))
        XCTAssertTrue(mutation.updatedLine.contains("[rolled: 2]"))
    }

    func testDSTTransitionUsesLocalCalendarDay() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
        let now = try date(year: 2026, month: 3, day: 9, hour: 9, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] DST task [status: active] [date: 2026-03-08]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        let mutation = try XCTUnwrap(coordinator.pendingMutation(for: task))

        XCTAssertTrue(mutation.updatedLine.contains("[date: 2026-03-09]"))
        XCTAssertTrue(mutation.updatedLine.contains("[rolled: 1]"))
    }

    func testInternationalDateLineTimezoneUsesLocalDate() throws {
        let calendar = gregorianCalendar(timeZone: TimeZone(identifier: "Pacific/Kiritimati")!)
        let now = try date(year: 2026, month: 1, day: 2, hour: 1, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] Date line task [status: active] [date: 2026-01-01]", fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"))
        let coordinator = RolloverCoordinator(dateProvider: FixedDateProvider(now: now), calendarProvider: FixedCalendarProvider(calendar: calendar))

        let mutation = try XCTUnwrap(coordinator.pendingMutation(for: task))

        XCTAssertTrue(mutation.updatedLine.contains("[date: 2026-01-02]"))
        XCTAssertTrue(mutation.updatedLine.contains("[rolled: 1]"))
    }

    private func gregorianCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0,
        second: Int = 0,
        calendar: Calendar
    ) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )))
    }
}
