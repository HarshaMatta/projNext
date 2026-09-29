import XCTest
@testable import Next

@MainActor
final class MutationTests: XCTestCase {
    func testCompletionPreservesIntervalTokens() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Test task [status: active] [date: 2026-06-15] [time: 14:00-15:30]",
            fileURL: fileURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL, mode: .success)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.linkWorkspaceFolder(at: rootURL)
        
        // Wait for async load to finish
        print("testCompletionPreservesIntervalTokens: waiting for load...")
        XCTAssertNil(store.task(for: task.id))
        
        // Run a small loop waiting or just use waitForAsyncStoreWork
        let maxRetries = 10
        var loaded = false
        for _ in 0..<maxRetries {
            if store.task(for: task.id) != nil {
                loaded = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        
        XCTAssertTrue(loaded, "Failed to load task into store")
        
        let loadedTask = try XCTUnwrap(store.task(for: task.id))
        print("testCompletionPreservesIntervalTokens: task loaded: \(loadedTask.rawLine)")
        
        let block = ScheduleBlock(
            id: loadedTask.id,
            title: "Test task",
            interval: loadedTask.scheduledTimeBlock!,
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        
        store.toggleCompletion(for: block)
        
        let updatedTask = try XCTUnwrap(store.task(for: task.id))
        print("testCompletionPreservesIntervalTokens: updated task: \(updatedTask.rawLine)")
        XCTAssertTrue(updatedTask.isCompletedCheckbox)
        XCTAssertEqual(updatedTask.effectiveStatus, .completed)
        XCTAssertEqual(updatedTask.scheduledTimeWindow, "14:00-15:30")
        XCTAssertTrue(updatedTask.rawLine.contains("[time: 14:00-15:30]"))
    }
    
    func testTargetedTransactionRollback() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        
        let taskA = try makeTask(rawLine: "- [ ] Task A [status: active] [date: 2026-06-15] [time: 09:00-10:00]", fileURL: fileURL, lineNumber: 0)
        let taskB = try makeTask(rawLine: "- [ ] Task B [status: active] [date: 2026-06-15] [time: 10:00-11:00]", fileURL: fileURL, lineNumber: 1)
        
        let worker = FailureTargetedFakeVaultWorker(tasks: [taskA, taskB])
        worker.setFailTaskID(taskA.id)
        
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.linkWorkspaceFolder(at: rootURL)
        
        // Wait for tasks to be loaded into store
        var loaded = false
        for _ in 0..<20 {
            if store.task(for: taskA.id) != nil && store.task(for: taskB.id) != nil {
                loaded = true
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(loaded, "Failed to load tasks into store")
        
        print("testTargetedTransactionRollback: tasks loaded")
        
        // Trigger update on Task B (succeeds)
        let newIntervalB = TimeIntervalBlock(rawValue: "11:00-12:30")
        let blockB = ScheduleBlock(id: taskB.id, title: "Task B", interval: taskB.scheduledTimeBlock!, palette: .none, isCompleted: false, isGhost: false)
        store.updateTaskInterval(for: blockB, to: newIntervalB)
        
        // Trigger update on Task A (fails due to targeted error)
        let newIntervalA = TimeIntervalBlock(rawValue: "09:30-10:30")
        let blockA = ScheduleBlock(id: taskA.id, title: "Task A", interval: taskA.scheduledTimeBlock!, palette: .none, isCompleted: false, isGhost: false)
        store.updateTaskInterval(for: blockA, to: newIntervalA)
        
        // Wait for async persistence to run and trigger fallback
        print("testTargetedTransactionRollback: waiting for persistence...")
        try? await Task.sleep(nanoseconds: 300_000_000)
        
        // Task A should have reverted back to its original time (09:00-10:00)
        let updatedA = try XCTUnwrap(store.task(for: taskA.id))
        print("testTargetedTransactionRollback: updatedA: \(updatedA.scheduledTimeWindow ?? "nil")")
        XCTAssertEqual(updatedA.scheduledTimeWindow, "09:00-10:00")
        
        // Task B should RETAIN its optimistic updated time (11:00-12:30)
        let updatedB = try XCTUnwrap(store.task(for: taskB.id))
        print("testTargetedTransactionRollback: updatedB: \(updatedB.scheduledTimeWindow ?? "nil")")
        XCTAssertEqual(updatedB.scheduledTimeWindow, "11:00-12:30")
    }
}

final class FailureTargetedFakeVaultWorker: VaultWorkering, @unchecked Sendable {
    private var failTaskID: String?
    private var tasks: [TaskItem] = []
    
    init(tasks: [TaskItem]) {
        self.tasks = tasks
    }
    
    func setFailTaskID(_ id: String?) {
        self.failTaskID = id
    }
    
    func loadSnapshotAndParse(rootURL: URL) async throws -> (tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        return (tasks, [], rootURL.appendingPathComponent("General.tasks.md"))
    }
    
    func writeMutation(mutation: ConflictSafeLineMutation) async throws -> ConflictSafeWriteResult {
        let taskID = "\(mutation.fileURL.path)#\(mutation.lineNumber)"
        if taskID == failTaskID {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        
        let parser = MarkdownTaskParser()
        if let index = tasks.firstIndex(where: { $0.id == taskID }),
           let parsedTask = parser.parseTaskLine(
                rawLine: mutation.updatedLine,
                fileURL: mutation.fileURL,
                lineNumber: mutation.lineNumber,
                fileModificationDate: Date(),
                projectTitle: tasks[index].projectTitle,
                isGeneralTask: tasks[index].isGeneralTask
           ) {
            tasks[index] = parsedTask
        }
        
        return .success
    }
    
    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) async throws -> ConflictSafeWriteResult {
        return .success
    }
    
    func deleteLine(deletion: ConflictSafeLineDeletion) async throws -> ConflictSafeWriteResult {
        return .success
    }
    
    func fileModificationDate(for fileURL: URL) async throws -> Date? {
        return Date()
    }
    
    func readContents(of fileURL: URL) async throws -> String {
        return ""
    }
    
    func ensureVaultStructure(at rootURL: URL) async throws {}
    func ensureFileExists(at fileURL: URL) async throws {}
    func createProjectFiles(named name: String) async throws {}
    func renameProjectFiles(from sourceName: String, to destinationName: String) async throws -> ConflictSafeWriteResult { .success }
    func deleteProjectFiles(named sourceName: String, reassigningTasksTo destinationName: String) async throws -> ConflictSafeWriteResult { .success }
    func appendTaskLinesAtomically(_ appends: [TaskLedgerBatchAppend]) async throws {}
    func readFrontmatterPalette(for noteURL: URL) async throws -> ProjectPalette {
        return .none
    }
    
    func overwriteFile(at fileURL: URL, with contents: String) async throws {}
    func flush() {}
}
