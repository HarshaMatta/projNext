import XCTest
@testable import Next

final class TaskQueryTests: XCTestCase {
    func testQueryFiltersProjectStatusScheduledDateAndLimit() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/tasks.md")
        let workspaceActive = try makeTask(
            rawLine: "- [ ] Active [status: active]",
            fileURL: fileURL,
            projectTitle: "Workspace"
        )
        let workspaceScheduled = try makeTask(
            rawLine: "- [ ] Scheduled [status: scheduled] [date: 2026-08-03] [time: 09:00-09:30]",
            fileURL: fileURL,
            lineNumber: 1,
            projectTitle: "Workspace"
        )
        let otherScheduled = try makeTask(
            rawLine: "- [ ] Other [status: scheduled] [date: 2026-08-04] [time: 10:00-10:30]",
            fileURL: fileURL,
            lineNumber: 2,
            projectTitle: "Other"
        )
        let completed = try makeTask(
            rawLine: "- [x] Done [status: completed] [date: 2026-08-03]",
            fileURL: fileURL,
            lineNumber: 3,
            projectTitle: "Workspace"
        )
        let tasks = [workspaceActive, workspaceScheduled, otherScheduled, completed]

        XCTAssertEqual(
            TaskQueryExecutor.query(tasks, matching: TaskQuery(projectTitle: " workspace ")).map(\.displayDescription),
            ["Active", "Scheduled", "Done"]
        )
        XCTAssertEqual(
            TaskQueryExecutor.query(tasks, matching: TaskQuery(status: .completed)).map(\.displayDescription),
            ["Done"]
        )
        XCTAssertEqual(
            TaskQueryExecutor.query(tasks, matching: TaskQuery(scheduled: true)).map(\.displayDescription),
            ["Scheduled", "Other"]
        )
        XCTAssertEqual(
            TaskQueryExecutor.query(tasks, matching: TaskQuery(scheduled: false, limit: 1)).map(\.displayDescription),
            ["Active"]
        )

        let interval = DateInterval(
            start: try date("2026-08-03"),
            end: try date("2026-08-04")
        )
        XCTAssertEqual(
            TaskQueryExecutor.query(tasks, matching: TaskQuery(dateRange: interval)).map(\.displayDescription),
            ["Scheduled", "Done"]
        )
    }

    func testCompletedStatusRequiresCheckboxAndEffectiveStatusAgreement() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/tasks.md")
        let valid = try makeTask(
            rawLine: "- [x] Valid [status: completed]",
            fileURL: fileURL
        )
        let inconsistent = TaskItem(
            id: "inconsistent",
            stableID: "inconsistent",
            rawLine: "- [ ] Inconsistent [status: completed]",
            displayDescription: "Inconsistent",
            projectTitle: "General",
            sourceFileURL: fileURL,
            sourceLineNumber: 1,
            sourceLineHash: "hash",
            sourceFileModificationDate: nil,
            isCompletedCheckbox: false,
            explicitStatus: .completed,
            effectiveStatus: .completed,
            scheduledDate: nil,
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: nil,
            isRolled: false
        )

        XCTAssertEqual(
            TaskQueryExecutor.query([valid, inconsistent], matching: TaskQuery(status: .completed)).map(\.id),
            [valid.id]
        )
    }

    private func date(_ value: String) throws -> Date {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return try XCTUnwrap(formatter.date(from: value))
    }
}

final class BatchTaskScopeResolverTests: XCTestCase {
    private let resolver = BatchTaskScopeResolver()

    func testResolvesCanonicalProjectAndNumberWord() {
        XCTAssertEqual(
            resolver.resolve(
                "Schedule the two unscheduled things in   workspace",
                projectTitles: ["Work", "Workspace"]
            ),
            .resolved(scope: .project("Workspace"), requestedCount: 2)
        )
    }

    func testPrefersLongestOverlappingProjectPhrase() {
        XCTAssertEqual(
            resolver.resolve("Complete all tasks in Design System", projectTitles: ["Design", "Design System"]),
            .resolved(scope: .project("Design System"), requestedCount: nil)
        )
    }

    func testUnknownAmbiguousAndAllProjectResults() {
        XCTAssertEqual(
            resolver.resolve("Schedule all tasks in Missing Project", projectTitles: ["Work"]),
            .unknownProject("Missing Project")
        )
        XCTAssertEqual(
            resolver.resolve("Schedule all tasks in work", projectTitles: ["Work", "work"]),
            .ambiguousProjects(["Work", "work"])
        )
        XCTAssertEqual(
            resolver.resolve("Schedule everything", projectTitles: ["Work", "Everything"]),
            .resolved(scope: .allProjects, requestedCount: nil)
        )
        XCTAssertEqual(
            resolver.resolve("Schedule all tasks in Everything", projectTitles: ["Everything"]),
            .resolved(scope: .project("Everything"), requestedCount: nil)
        )
    }

    func testCountValidationIsHardConstraint() {
        XCTAssertEqual(
            resolver.validateCount(3, available: 2, scope: .project("Work")),
            .countMismatch(requested: 3, available: 2)
        )
        XCTAssertEqual(
            resolver.validateCount(2, available: 4, scope: .project("Work")),
            .resolved(scope: .project("Work"), requestedCount: 2)
        )
    }
}
