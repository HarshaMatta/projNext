import XCTest
@testable import Next

final class SchedulingConstraintSolverTests: XCTestCase {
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
            lunchDurationMinutes: 60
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
}
