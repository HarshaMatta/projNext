import XCTest
@testable import Next

@MainActor
final class DashboardMetricsEngineTests: XCTestCase {
    func testComputesMetricsForMixedDay() throws {
        let calendar = testCalendar()
        let today = makeDate(year: 2026, month: 8, day: 20, calendar: calendar)
        let todayStr = MarkdownTaskParser.isoDateFormatter.string(from: today)
        let tasks = [
            try makeTask(rawLine: "- [x] Complete [date: \(todayStr)] [time: 09:00-10:30]", fileURL: fixtureURL("complete")),
            try makeTask(rawLine: "- [ ] Incomplete [date: \(todayStr)] [time: 11:00-12:00]", fileURL: fixtureURL("incomplete")),
            try makeTask(rawLine: "- [ ] Untimed [date: \(todayStr)]", fileURL: fixtureURL("untimed")),
            try makeTask(rawLine: "- [ ] Tomorrow [date: 2026-08-21] [time: 09:00-11:00]", fileURL: fixtureURL("tomorrow"))
        ]

        let snapshot = DashboardMetricsEngine.computeSnapshot(from: tasks, availability: .default, now: today)

        XCTAssertEqual(snapshot.totalTodayCount, 3)
        XCTAssertEqual(snapshot.completedTodayCount, 1)
        XCTAssertEqual(snapshot.todayVelocity, 1.0 / 3.0, accuracy: 0.000_1)
    }

    func testUsesZeroForDayWithoutScheduledTasks() throws {
        let calendar = testCalendar()
        let today = makeDate(year: 2026, month: 8, day: 20, calendar: calendar)
        let task = try makeTask(rawLine: "- [ ] Later [date: 2099-01-01]", fileURL: fixtureURL("later"))
        let snapshot = DashboardMetricsEngine.computeSnapshot(from: [task], availability: .default, now: today)

        XCTAssertEqual(snapshot.completedTodayCount, 0)
        XCTAssertEqual(snapshot.totalTodayCount, 0)
        XCTAssertEqual(snapshot.todayVelocity, 0.0)
    }

    func testReturnsOnlyUndoneHighlyRolledTasksInDescendingOrder() throws {
        let tasks = [
            try makeTask(rawLine: "- [ ] Zero [rolled: 0]", fileURL: fixtureURL("zero")),
            try makeTask(rawLine: "- [ ] One [rolled: 1]", fileURL: fixtureURL("one")),
            try makeTask(rawLine: "- [ ] Two [rolled: 2]", fileURL: fixtureURL("two")),
            try makeTask(rawLine: "- [ ] Five [rolled: 5]", fileURL: fixtureURL("five")),
            try makeTask(rawLine: "- [x] Completed [rolled: 8]", fileURL: fixtureURL("completed"))
        ]

        let snapshot = DashboardMetricsEngine.computeSnapshot(from: tasks, availability: .default)

        XCTAssertEqual(snapshot.highFrictionTasks.map(\.displayDescription), ["Five", "Two"])
    }

    func testVaultHealthWarningAggregation() throws {
        let tasks = [
            try makeTask(rawLine: "- [ ] Warning 1 [date: invalid-date]", fileURL: fixtureURL("w1")),
            try makeTask(rawLine: "- [ ] Clean task", fileURL: fixtureURL("clean"))
        ]

        let snapshot = DashboardMetricsEngine.computeSnapshot(from: tasks, availability: .default)

        XCTAssertEqual(snapshot.vaultHealth.totalWarnings, 1)
        XCTAssertEqual(snapshot.vaultHealth.taskCountWithWarnings, 1)
        XCTAssertEqual(snapshot.vaultHealth.warningsByType[.invalidDate], 1)
    }

    func testUsesActualSpentTimeAndRetainsOverCapacitySignal() throws {
        let calendar = testCalendar()
        let today = makeDate(year: 2026, month: 8, day: 20, calendar: calendar)
        let todayStr = MarkdownTaskParser.isoDateFormatter.string(from: today)
        let tasks = [
            try makeTask(rawLine: "- [ ] In progress [date: \(todayStr)] [estimate: 4h] [spent: 30m]", fileURL: fixtureURL("progress")),
            try makeTask(rawLine: "- [x] Done [date: \(todayStr)] [estimate: 4h] [spent: 1h]", fileURL: fixtureURL("done"))
        ]

        let snapshot = DashboardMetricsEngine.computeSnapshot(from: tasks, availability: .default, now: today)

        XCTAssertEqual(snapshot.plannedFocusMinutesToday, 480)
        XCTAssertEqual(snapshot.completedFocusMinutesToday, 90)
        XCTAssertGreaterThan(snapshot.capacityFillPercentage, 1)
    }

    private func testCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func makeDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func fixtureURL(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/DashboardMetricsEngineTests/\(name).tasks.md")
    }
}
