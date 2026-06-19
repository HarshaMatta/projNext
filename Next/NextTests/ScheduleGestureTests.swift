import XCTest
@testable import Next

@MainActor
final class ScheduleGestureTests: XCTestCase {
    private var tempDir: URL!
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = try makeTemporaryDirectory()
    }
    
    override func tearDownWithError() throws {
        tempDir = nil
        try super.tearDownWithError()
    }
    
    func testUpdateTaskProperties() async throws {
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        let taskLine = "- [ ] Initial Description [status: active] [date: 2026-06-15] [time: 09:00-10:00]"
        try taskLine.write(to: generalTasksURL, atomically: true, encoding: .utf8)
        
        let parser = MarkdownTaskParser()
        let parsedTask = try XCTUnwrap(parser.parseTaskLine(
            rawLine: taskLine,
            fileURL: generalTasksURL,
            lineNumber: 1,
            fileModificationDate: Date(),
            projectTitle: "General",
            isGeneralTask: true
        ))
        
        let worker = FakeVaultWorker(tasks: [parsedTask], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler()
        )
        store.applyLinkedVault(rootURL: tempDir)
        store.applyVaultSnapshot(tasks: [parsedTask], routes: [], generalTasksURL: generalTasksURL)
        
        let mutationService = TaskMutationService(state: store, worker: worker)
        
        let block = ScheduleBlock(
            id: parsedTask.id,
            title: parsedTask.displayDescription,
            interval: parsedTask.scheduledTimeBlock!,
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        
        let newInterval = TimeIntervalBlock(startHour: 10, startMinute: 30, endHour: 12, endMinute: 0)
        mutationService.updateTaskProperties(
            for: block,
            newDescription: "Updated Description",
            newDate: "2026-06-16",
            newInterval: newInterval
        )
        
        try await Task.sleep(nanoseconds: 300_000_000)
        
        let updatedTask = try XCTUnwrap(store.task(for: parsedTask.id))
        XCTAssertEqual(updatedTask.displayDescription, "Updated Description")
        XCTAssertEqual(updatedTask.scheduledDate, "2026-06-16")
        XCTAssertEqual(updatedTask.scheduledTimeWindow, "10:30-12:00")
        XCTAssertEqual(updatedTask.effectiveStatus, .scheduled)
    }
    
    func testRemoveTaskTiming() async throws {
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        let taskLine = "- [ ] Task To Unschedule [status: scheduled] [date: 2026-06-15] [time: 09:00-10:00]"
        try taskLine.write(to: generalTasksURL, atomically: true, encoding: .utf8)
        
        let parser = MarkdownTaskParser()
        let parsedTask = try XCTUnwrap(parser.parseTaskLine(
            rawLine: taskLine,
            fileURL: generalTasksURL,
            lineNumber: 1,
            fileModificationDate: Date(),
            projectTitle: "General",
            isGeneralTask: true
        ))
        
        let worker = FakeVaultWorker(tasks: [parsedTask], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler()
        )
        store.applyLinkedVault(rootURL: tempDir)
        store.applyVaultSnapshot(tasks: [parsedTask], routes: [], generalTasksURL: generalTasksURL)
        
        let mutationService = TaskMutationService(state: store, worker: worker)
        
        let block = ScheduleBlock(
            id: parsedTask.id,
            title: parsedTask.displayDescription,
            interval: parsedTask.scheduledTimeBlock!,
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        
        mutationService.removeTaskTiming(for: block)
        
        try await Task.sleep(nanoseconds: 300_000_000)
        
        let updatedTask = try XCTUnwrap(store.task(for: parsedTask.id))
        XCTAssertNil(updatedTask.scheduledTimeWindow)
        XCTAssertNil(updatedTask.scheduledTimeBlock)
        XCTAssertEqual(updatedTask.scheduledDate, "2026-06-15")
        XCTAssertEqual(updatedTask.effectiveStatus, .active)
    }
}
