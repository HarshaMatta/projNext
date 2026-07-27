import XCTest
@testable import Next

@MainActor
final class ProjectionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProjectAccentCatalog.shared.replaceCatalog([:])
    }

    func testOverlappingTasksPreserved() throws {
        ProjectAccentCatalog.shared.setPalette(.matcha, for: "DEAL.II")
        let rootURL = try makeTemporaryDirectory()
        let tasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let builder = WorkspaceProjectionBuilder()
        let first = try makeTask(
            rawLine: "- [ ] [DEAL.II] First scheduled task [date: 2026-06-15] [time: 09:00-09:30]",
            fileURL: tasksURL,
            lineNumber: 0
        )
        let second = try makeTask(
            rawLine: "- [ ] Second scheduled task [date: 2026-06-15] [time: 09:00-09:30]",
            fileURL: tasksURL,
            lineNumber: 1
        )

        let projection = builder.build(from: [first, second])
        let blocks = projection.scheduledBlocksByDate["2026-06-15"] ?? []

        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(Set(blocks.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(blocks.map(\.interval.rawValue), ["09:00-09:30", "09:00-09:30"])
        let firstBlock = try XCTUnwrap(blocks.first { $0.id == first.id })
        XCTAssertEqual(firstBlock.title, "First scheduled task")
        XCTAssertEqual(firstBlock.palette, .matcha)
    }

    func testCompletedTasksRemainOnSchedule() throws {
        let rootURL = try makeTemporaryDirectory()
        let tasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let builder = WorkspaceProjectionBuilder()
        let completed = try makeTask(
            rawLine: "- [x] Completed scheduled task [status: completed] [date: 2026-06-15] [time: 10:00-11:30]",
            fileURL: tasksURL,
            lineNumber: 0
        )

        let projection = builder.build(from: [completed])
        let block = try XCTUnwrap(projection.scheduledBlocksByDate["2026-06-15"]?.first)

        XCTAssertEqual(block.id, completed.id)
        XCTAssertEqual(block.title, "Completed scheduled task")
        XCTAssertEqual(block.interval.rawValue, "10:00-11:30")
        XCTAssertEqual(block.palette, .none)
        XCTAssertTrue(block.isCompleted)
        XCTAssertFalse(block.isGhost)
        XCTAssertTrue(projection.stagingBacklogTasks.isEmpty)
        XCTAssertTrue(projection.stagingTasksByDateIndex.isEmpty)
    }

    func testTasksSortedByPriority() throws {
        let rootURL = try makeTemporaryDirectory()
        let tasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let builder = WorkspaceProjectionBuilder()
        let p3Task = try makeTask(
            rawLine: "- [ ] Low priority task [status: active] [priority: P3]",
            fileURL: tasksURL,
            lineNumber: 1
        )
        let p1Task = try makeTask(
            rawLine: "- [ ] High priority task [status: active] [priority: P1]",
            fileURL: tasksURL,
            lineNumber: 2
        )

        let projection = builder.build(from: [p3Task, p1Task])
        XCTAssertEqual(projection.stagingBacklogTasks.map(\.id), [p1Task.id, p3Task.id])
    }
}
