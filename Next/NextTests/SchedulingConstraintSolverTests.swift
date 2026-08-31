import XCTest
@testable import Next

final class SchedulingConstraintSolverTests: XCTestCase {
    func testProjectScopeAndMaximumTaskCountAreEnforced() throws {
        let fileURL = try makeTemporaryDirectory().appendingPathComponent("Tasks.tasks.md")
        let workspaceFirst = try makeTask(
            rawLine: "- [ ] Workspace first [priority: P1] <!-- id: workspace-first -->",
            fileURL: fileURL,
            projectTitle: "Workspace"
        )
        let workspaceSecond = try makeTask(
            rawLine: "- [ ] Workspace second [priority: P2] <!-- id: workspace-second -->",
            fileURL: fileURL,
            lineNumber: 1,
            projectTitle: "Workspace"
        )
        let other = try makeTask(
            rawLine: "- [ ] Other [priority: P1] <!-- id: other -->",
            fileURL: fileURL,
            lineNumber: 2,
            projectTitle: "Other"
        )

        let proposals = SchedulingConstraintSolver.proposeWeekPlan(
            stagingTasks: [other, workspaceSecond, workspaceFirst],
            targetDates: ["2026-08-03"],
            existingSchedule: [:],
            projectTitle: " workspace ",
            maximumTasks: 1
        )

        XCTAssertEqual(proposals.map(\.task.id), [workspaceFirst.id])
    }

    func testProposeWeekPlanFitsP1TasksFirstAndRespectsDuration() throws {
        let tempDir = try makeTemporaryDirectory()
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")

        let p3Task = try makeTask(
            rawLine: "- [ ] Low priority task [status: active] [priority: P3] [estimate: 30m]",
            fileURL: fileURL,
            lineNumber: 1
        )
        let p1Task = try makeTask(
            rawLine: "- [ ] High priority big task [status: active] [priority: P1] [estimate: 1h]",
            fileURL: fileURL,
            lineNumber: 2
        )

        let targetDates = ["2026-08-01"]
        let availability = AvailabilityModel(
            workStartHour: 9,
            workEndHour: 17,
            lunchStartHour: 12,
            lunchDurationMinutes: 60,
            activeWeekdayIndexes: Set(1...7)
        )

        let proposals = SchedulingConstraintSolver.proposeWeekPlan(
            stagingTasks: [p3Task, p1Task],
            targetDates: targetDates,
            existingSchedule: [:],
            availability: availability
        )

        XCTAssertEqual(proposals.count, 2)

        // P1 task should be scheduled first at 09:00-10:00
        let firstProposal = try XCTUnwrap(proposals.first { $0.task.id == p1Task.id })
        XCTAssertEqual(firstProposal.scheduledDate, "2026-08-01")
        XCTAssertEqual(firstProposal.scheduledTimeWindow, "09:00-10:00")

        // P3 task should be scheduled after at 10:00-10:30
        let secondProposal = try XCTUnwrap(proposals.first { $0.task.id == p3Task.id })
        XCTAssertEqual(secondProposal.scheduledDate, "2026-08-01")
        XCTAssertEqual(secondProposal.scheduledTimeWindow, "10:00-10:30")
    }

    func testProposeWeekPlanSkipsAlreadyCompletedOrScheduledTasks() throws {
        let tempDir = try makeTemporaryDirectory()
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")

        let completedTask = try makeTask(
            rawLine: "- [x] Done task [status: completed]",
            fileURL: fileURL,
            lineNumber: 1
        )

        let proposals = SchedulingConstraintSolver.proposeWeekPlan(
            stagingTasks: [completedTask],
            targetDates: ["2026-08-01"],
            existingSchedule: [:]
        )

        XCTAssertTrue(proposals.isEmpty)
    }

    func testDeadlineSortsBeforePriorityAndInactiveWeekdaysAreSkipped() throws {
        let fileURL = try makeTemporaryDirectory().appendingPathComponent("General.tasks.md")
        let urgentDeadline = try makeTask(
            rawLine: "- [ ] Deadline [priority: P4] [deadline: 2026-08-03] [estimate: 30m]",
            fileURL: fileURL, lineNumber: 0
        )
        let highPriority = try makeTask(
            rawLine: "- [ ] Priority [priority: P1] [estimate: 30m]",
            fileURL: fileURL, lineNumber: 1
        )
        let availability = AvailabilityModel(
            workStartHour: 9, workEndHour: 11, lunchStartHour: 12, lunchDurationMinutes: 0,
            activeWeekdayIndexes: [2], defaultTimeZoneIdentifier: "UTC"
        )
        let proposals = SchedulingConstraintSolver.proposeWeekPlan(
            stagingTasks: [highPriority, urgentDeadline],
            targetDates: ["2026-08-02", "2026-08-03"],
            existingSchedule: [:], availability: availability
        )
        XCTAssertEqual(proposals.count, 2)
        XCTAssertEqual(proposals.first?.task.displayDescription, "Deadline")
        XCTAssertTrue(proposals.allSatisfy { $0.scheduledDate == "2026-08-03" })
    }

    func testWeekPlanProposalEditsOnlySelectedPlacementsBeforeCommit() throws {
        let fileURL = try makeTemporaryDirectory().appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Review plan [status: active] <!-- id: task-123 -->",
            fileURL: fileURL,
            lineNumber: 0
        )
        let initial = BatchTaskMutationRequest(
            task: task,
            updatedLine: "- [ ] Review plan [status: scheduled] [date: 2026-08-03] [time: 09:00-10:00] <!-- id: task-123 -->",
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: "2026-08-03",
            scheduledTimeWindow: "09:00-10:00",
            scheduledTimeBlock: TimeIntervalBlock(rawValue: "09:00-10:00"),
            rolledCount: nil,
            isRolled: false
        )

        var proposal = WeekPlanProposal(requests: [initial])
        proposal.updatePlacement(
            id: task.id,
            scheduledDate: "2026-08-04",
            scheduledTimeWindow: "13:30-14:15"
        )

        let edited = try XCTUnwrap(proposal.selectedRequests.first)
        XCTAssertEqual(edited.scheduledDate, "2026-08-04")
        XCTAssertEqual(edited.scheduledTimeWindow, "13:30-14:15")
        XCTAssertTrue(edited.updatedLine.contains("[date: 2026-08-04]"))
        XCTAssertTrue(edited.updatedLine.contains("[time: 13:30-14:15]"))
        XCTAssertTrue(edited.updatedLine.contains("<!-- id: task-123 -->"))

        proposal.setIncluded(false, for: task.id)
        XCTAssertTrue(proposal.selectedRequests.isEmpty)
    }

    func testWeekPlanProposalRejectsAnEditedCalendarConflict() throws {
        let fileURL = try makeTemporaryDirectory().appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Write brief [estimate: 1h] <!-- id: proposal-conflict -->",
            fileURL: fileURL,
            lineNumber: 0
        )
        let request = BatchTaskMutationRequest(
            task: task,
            updatedLine: "- [ ] Write brief [status: scheduled] [date: 2026-07-27] [time: 09:00-10:00] <!-- id: proposal-conflict -->",
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: "2026-07-27",
            scheduledTimeWindow: "09:00-10:00",
            scheduledTimeBlock: TimeIntervalBlock(rawValue: "09:00-10:00"),
            rolledCount: nil,
            isRolled: false
        )
        let busy = ScheduleBlock(
            id: "calendar-busy", title: "Calendar meeting",
            interval: TimeIntervalBlock(rawValue: "10:00-11:00"),
            palette: .slate, isCompleted: false, isGhost: true
        )
        let availability = AvailabilityModel(
            workStartHour: 9, workEndHour: 17,
            lunchStartHour: 12, lunchDurationMinutes: 0,
            activeWeekdayIndexes: [2]
        )
        var proposal = WeekPlanProposal(requests: [request])
        proposal.updatePlacement(
            id: task.id,
            scheduledDate: "2026-07-27",
            scheduledTimeWindow: "10:00-11:00"
        )

        XCTAssertEqual(
            proposal.validationIssues(
                existingSchedule: ["2026-07-27": [busy]],
                availability: availability
            )[task.id],
            "Conflicts with busy or protected time"
        )
    }

    func testWeekPlanProposalRejectsProtectedTimeAndCrossPlacementConflicts() throws {
        let fileURL = try makeTemporaryDirectory().appendingPathComponent("General.tasks.md")
        let first = try makeTask(rawLine: "- [ ] First [estimate: 1h] <!-- id: first -->", fileURL: fileURL, lineNumber: 0)
        let second = try makeTask(rawLine: "- [ ] Second [estimate: 1h] <!-- id: second -->", fileURL: fileURL, lineNumber: 1)
        func request(_ task: TaskItem) -> BatchTaskMutationRequest {
            BatchTaskMutationRequest(
                task: task,
                updatedLine: task.rawLine,
                isCompletedCheckbox: false, explicitStatus: .scheduled, effectiveStatus: .scheduled,
                scheduledDate: "2026-07-27", scheduledTimeWindow: "09:00-10:00",
                scheduledTimeBlock: TimeIntervalBlock(rawValue: "09:00-10:00"),
                rolledCount: nil, isRolled: false
            )
        }
        let availability = AvailabilityModel(
            workStartHour: 9, workEndHour: 17, lunchStartHour: 12, lunchDurationMinutes: 0,
            activeWeekdayIndexes: [2],
            protectedWindows: [.init(startMinutes: 13 * 60, endMinutes: 14 * 60)]
        )
        var proposal = WeekPlanProposal(requests: [request(first), request(second)])
        proposal.updatePlacement(id: first.id, scheduledDate: "2026-07-27", scheduledTimeWindow: "13:00-14:00")
        proposal.updatePlacement(id: second.id, scheduledDate: "2026-07-27", scheduledTimeWindow: "09:00-10:00")

        let issues = proposal.validationIssues(existingSchedule: [:], availability: availability)
        XCTAssertEqual(issues[first.id], "Conflicts with busy or protected time")

        proposal.updatePlacement(id: first.id, scheduledDate: "2026-07-27", scheduledTimeWindow: "09:00-10:00")
        let crossPlacementIssues = proposal.validationIssues(existingSchedule: [:], availability: availability)
        XCTAssertEqual(crossPlacementIssues[second.id], "Conflicts with busy or protected time")
    }
}
