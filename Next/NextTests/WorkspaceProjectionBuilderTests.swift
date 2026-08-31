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

    func testBuildCoalescesDuplicateStableIDsInsteadOfCrashing() throws {
        let rootURL = try makeTemporaryDirectory()
        let stableID = "11111111-1111-1111-1111-111111111111"
        let first = try makeTask(
            rawLine: "- [ ] First copy <!-- id: \(stableID) -->",
            fileURL: rootURL.appendingPathComponent("General.tasks.md")
        )
        let duplicate = try makeTask(
            rawLine: "- [ ] Duplicate copy <!-- id: \(stableID) -->",
            fileURL: rootURL.appendingPathComponent("Project.tasks.md"),
            projectTitle: "Project"
        )

        let projection = WorkspaceProjectionBuilder().build(from: [first, duplicate])

        XCTAssertEqual(projection.tasksByID.count, 1)
        XCTAssertEqual(projection.projectTaskGroups.flatMap(\.tasks).count, 1)
    }

    // MARK: - Regression: cross-project reordering on completion (total-order sort)

    /// Completing a task changes its sort rank, which causes the global task array to be
    /// re-sorted. Before the fix, `WorkspaceStore.currentTasks` returned
    /// `Array(tasksByID.values)`, whose iteration order is undefined. When that
    /// non-deterministic array was fed into `build(from:)` the unstable Swift sort could
    /// produce different task-ID sequences for unrelated projects on consecutive calls.
    ///
    /// This test verifies the comparator is a *strict total order* by asserting that
    /// `build(from:)` produces identical group-task-ID sequences regardless of the
    /// permutation of the input array.
    func testSortComparatorIsTotalOrderAcrossInputPermutations() throws {
        let rootURL = try makeTemporaryDirectory()
        let fileA = rootURL.appendingPathComponent("Alpha.tasks.md")
        let fileB = rootURL.appendingPathComponent("Beta.tasks.md")

        // Two tasks with the same description across different files — previously
        // the comparator's cross-file tiebreaker had unresolved ties here.
        let a1 = try makeTask(rawLine: "- [ ] Same name <!-- id: 00000000-0000-0000-0000-000000000001 --> [status: active]", fileURL: fileA, lineNumber: 0, projectTitle: "Alpha")
        let a2 = try makeTask(rawLine: "- [ ] Same name <!-- id: 00000000-0000-0000-0000-000000000002 --> [status: active]", fileURL: fileA, lineNumber: 1, projectTitle: "Alpha")
        let b1 = try makeTask(rawLine: "- [ ] Same name <!-- id: 00000000-0000-0000-0000-000000000003 --> [status: active]", fileURL: fileB, lineNumber: 0, projectTitle: "Beta")
        let b2 = try makeTask(rawLine: "- [ ] Different name <!-- id: 00000000-0000-0000-0000-000000000004 --> [status: active]", fileURL: fileB, lineNumber: 1, projectTitle: "Beta")

        let builder = WorkspaceProjectionBuilder()
        let allTasks = [a1, a2, b1, b2]

        // Enumerate every permutation of the four tasks.
        let permutations = allTasks.permutations()
        XCTAssertFalse(permutations.isEmpty)

        let referenceProjection = builder.build(from: allTasks)
        let referenceAlphaIDs = referenceProjection.projectTaskGroups.first(where: { $0.title == "Alpha" })?.tasks.map(\.id) ?? []
        let referenceBetaIDs  = referenceProjection.projectTaskGroups.first(where: { $0.title == "Beta"  })?.tasks.map(\.id) ?? []

        for permutation in permutations {
            let projection = builder.build(from: permutation)
            let alphaIDs = projection.projectTaskGroups.first(where: { $0.title == "Alpha" })?.tasks.map(\.id) ?? []
            let betaIDs  = projection.projectTaskGroups.first(where: { $0.title == "Beta"  })?.tasks.map(\.id) ?? []
            let permIDs = permutation.map(\.id)
            XCTAssertEqual(alphaIDs, referenceAlphaIDs, "Alpha task order failed for permutation \(permIDs)")
            XCTAssertEqual(betaIDs,  referenceBetaIDs,  "Beta task order failed for permutation \(permIDs)")
        }
    }

    /// Simulates the exact user-facing bug: completing a task in Project A must not alter
    /// the task-ID order in Project B.
    func testCompletingTaskInProjectADoesNotReorderProjectB() throws {
        let rootURL = try makeTemporaryDirectory()
        let fileA = rootURL.appendingPathComponent("Alpha.tasks.md")
        let fileB = rootURL.appendingPathComponent("Beta.tasks.md")
        let builder = WorkspaceProjectionBuilder()

        let a1 = try makeTask(rawLine: "- [ ] Alpha task 1 [status: active]", fileURL: fileA, lineNumber: 0, projectTitle: "Alpha")
        let b1 = try makeTask(rawLine: "- [ ] Beta task 1 [status: active]",  fileURL: fileB, lineNumber: 0, projectTitle: "Beta")
        let b2 = try makeTask(rawLine: "- [ ] Beta task 2 [status: active]",  fileURL: fileB, lineNumber: 1, projectTitle: "Beta")
        let b3 = try makeTask(rawLine: "- [ ] Beta task 3 [status: active]",  fileURL: fileB, lineNumber: 2, projectTitle: "Beta")

        // Baseline: record Beta's ID order before any completion.
        let baseline = builder.build(from: [a1, b1, b2, b3])
        let betaIDsBefore = baseline.projectTaskGroups.first(where: { $0.title == "Beta" })?.tasks.map(\.id) ?? []
        XCTAssertEqual(betaIDsBefore, [b1.id, b2.id, b3.id])

        // Simulate completing a1 (only its `isCompletedCheckbox` flips).
        let a1Completed = try makeTask(rawLine: "- [x] Alpha task 1 [status: completed]", fileURL: fileA, lineNumber: 0, projectTitle: "Alpha")

        // Apply the same optimistic update that `applyOptimisticLineMutation` performs:
        // replace a1 in the current-task array and rebuild.
        let updatedTasks = [a1Completed, b1, b2, b3]
        let afterCompletion = builder.build(from: updatedTasks)
        let betaIDsAfter = afterCompletion.projectTaskGroups.first(where: { $0.title == "Beta" })?.tasks.map(\.id) ?? []

        XCTAssertEqual(betaIDsAfter, betaIDsBefore,
                       "Completing a task in Alpha must not alter the task-ID order in Beta")
    }

    func testBuildPreservesKnownEmptyProjectsInProjection() throws {
        let rootURL = try makeTemporaryDirectory()
        let generalURL = rootURL.appendingPathComponent("General.tasks.md")
        let calendar = fixedCalendar()
        let builder = WorkspaceProjectionBuilder(
            calendarProvider: FixedCalendarProvider(calendar: calendar),
            dateProvider: FixedDateProvider(now: fixedDate(calendar: calendar))
        )

        let task = try makeTask(
            rawLine: "- [ ] General task [status: active]",
            fileURL: generalURL,
            lineNumber: 0
        )

        let projection = builder.build(from: [task], knownProjectTitles: ["General", "Design System", "Architecture"])

        XCTAssertEqual(projection.projectTaskGroups.map(\.title), ["General", "Architecture", "Design System"])
        XCTAssertEqual(projection.projectTaskGroups.first(where: { $0.title == "Architecture" })?.tasks.count, 0)
        XCTAssertEqual(projection.projectTaskGroups.first(where: { $0.title == "Design System" })?.tasks.count, 0)
        XCTAssertEqual(projection.projectTaskGroups.first(where: { $0.title == "General" })?.tasks.count, 1)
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

// MARK: - Permutation helper (test-only)
private extension Array {
    func permutations() -> [[Element]] {
        guard count > 1 else { return [self] }
        var result: [[Element]] = []
        for (i, element) in enumerated() {
            var rest = self
            rest.remove(at: i)
            for permutation in rest.permutations() {
                result.append([element] + permutation)
            }
        }
        return result
    }
}
