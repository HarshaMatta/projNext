import Foundation
import XCTest
@testable import Next

struct FixedDateProvider: DateProviding {
    let now: Date
}

struct FixedCalendarProvider: CalendarProviding {
    let calendar: Calendar
}

final class StaticBookmarkResolver: BookmarkResolving, @unchecked Sendable {
    let result: Result<URL, Error>

    init(result: Result<URL, Error>) {
        self.result = result
    }

    func resolvedVaultURL() throws -> URL {
        try result.get()
    }
}

final class AllowingSecurityScopeManager: SecurityScopeManaging {
    var shouldAllowAccess = true
    private(set) var startedURLs: [URL] = []
    private(set) var stoppedURLs: [URL] = []

    func startAccessing(_ url: URL) -> Bool {
        startedURLs.append(url)
        return shouldAllowAccess
    }

    func stopAccessing(_ url: URL) {
        stoppedURLs.append(url)
    }
}

final class PassthroughFileCoordinator: FileCoordinating {
    func coordinateRead<T>(at url: URL, block: (URL) throws -> T) throws -> T {
        try block(url)
    }

    func coordinateWrite<T>(at url: URL, block: @escaping (URL) throws -> T) throws -> T {
        try block(url)
    }
}

final class NoopVaultFilePresenterManager: VaultFilePresentationManaging {
    func present(ledgerURLs: Set<URL>, eventHandler: @escaping (VaultFilePresentationEvent) -> Void) {}
    func stopPresenting() {}
}

@MainActor
final class SpyRolloverScheduler: RolloverScheduling {
    private(set) var scheduledHandler: (@MainActor () -> Void)?
    private(set) var didInvalidate = false

    func schedule(_ handler: @escaping @MainActor () -> Void) {
        scheduledHandler = handler
    }

    func invalidate() {
        didInvalidate = true
        scheduledHandler = nil
    }
}

nonisolated final class FlushCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return _count
    }
    func increment() {
        lock.lock()
        _count += 1
        lock.unlock()
    }
}

actor FakeVaultWorker: VaultWorkering {
    enum Mode {
        case success
        case conflict
        case throwError
        case unavailable(URL)
    }

    private let parser = MarkdownTaskParser()
    private var tasks: [TaskItem]
    private let routes: [ProjectVaultRoute]
    private let generalTasksURL: URL
    private var mode: Mode
    private(set) var mutations: [ConflictSafeLineMutation] = []
    private(set) var createdProjectNames: [String] = []
    private(set) var renamedProjects: [(String, String)] = []
    private(set) var deletedProjects: [(String, String)] = []
    private(set) var overwriteCallCount = 0
    private(set) var batchAppendCallCount = 0
    private(set) var batchAppends: [[TaskLedgerBatchAppend]] = []
    
    private let flushCounter = FlushCounter()
    nonisolated var flushCalledCount: Int {
        flushCounter.count
    }

    init(tasks: [TaskItem], routes: [ProjectVaultRoute] = [], generalTasksURL: URL, mode: Mode = .success) {
        self.tasks = tasks
        self.routes = routes
        self.generalTasksURL = generalTasksURL
        self.mode = mode
    }

    func setMode(_ mode: Mode) {
        self.mode = mode
    }

    func loadSnapshotAndParse(rootURL: URL) async throws -> (tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        if case .unavailable(let url) = mode {
            throw VaultFileAvailabilityError.unavailable(url)
        }
        return (tasks, routes, generalTasksURL)
    }

    func writeMutation(mutation: ConflictSafeLineMutation) async throws -> ConflictSafeWriteResult {
        mutations.append(mutation)

        switch mode {
        case .success:
            if let index = tasks.firstIndex(where: { $0.id == "\(mutation.fileURL.path)#\(mutation.lineNumber)" }),
               let parsedTask = parser.parseTaskLine(
                    rawLine: mutation.updatedLine,
                    fileURL: mutation.fileURL,
                    lineNumber: mutation.lineNumber,
                    fileModificationDate: Date(timeIntervalSince1970: 100),
                    projectTitle: tasks[index].projectTitle,
                    isGeneralTask: tasks[index].isGeneralTask
               ) {
                tasks[index] = parsedTask
            }
            return .success
        case .conflict:
            return .conflict
        case .throwError:
            throw CocoaError(.fileWriteOutOfSpace)
        case .unavailable:
            throw VaultFileAvailabilityError.unavailable(mutation.fileURL)
        }
    }

    func writeMutationsAtomically(_ batch: [ConflictSafeLineMutation]) async throws -> ConflictSafeWriteResult {
        for mutation in batch {
            if case .conflict = try await writeMutation(mutation: mutation) {
                return .conflict
            }
        }

        for (fileURL, fileMutations) in Dictionary(grouping: batch, by: \.fileURL) {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            let existing = try String(contentsOf: fileURL, encoding: .utf8)
            var lines = existing.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            for mutation in fileMutations {
                guard lines.indices.contains(mutation.lineNumber) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                lines[mutation.lineNumber] = mutation.updatedLine
            }
            try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        }
        return .success
    }

    func applyTaskTransaction(
        mutations batch: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion]
    ) async throws -> ConflictSafeWriteResult {
        switch mode {
        case .conflict:
            return .conflict
        case .throwError:
            throw CocoaError(.fileWriteOutOfSpace)
        case .unavailable(let url):
            throw VaultFileAvailabilityError.unavailable(url)
        case .success:
            break
        }

        if case .conflict = try await writeMutationsAtomically(batch) {
            return .conflict
        }
        for deletion in deletions {
            if case .conflict = try await deleteLine(deletion: deletion) {
                return .conflict
            }
        }
        for append in appends {
            for line in append.lines {
                if case .conflict = try await appendLine(
                    line,
                    to: append.fileURL,
                    expectedModificationDate: nil
                ) {
                    return .conflict
                }
            }
        }
        try await appendTaskLinesAtomically(appends)
        return .success
    }

    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) async throws -> ConflictSafeWriteResult {
        let lineNumber = tasks.filter { $0.sourceFileURL == fileURL }.count
        let projectTitle = fileURL.deletingPathExtension().deletingPathExtension().lastPathComponent
        let isGeneral = fileURL.lastPathComponent.contains("General")
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let existingContents = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let separator = existingContents.isEmpty || existingContents.hasSuffix("\n") ? "" : "\n"
        try (existingContents + separator + line + "\n").write(
            to: fileURL,
            atomically: true,
            encoding: .utf8
        )
        
        if let task = parser.parseTaskLine(
            rawLine: line,
            fileURL: fileURL,
            lineNumber: lineNumber,
            fileModificationDate: Date(timeIntervalSince1970: 100),
            projectTitle: projectTitle,
            isGeneralTask: isGeneral
        ) {
            tasks.append(task)
        }
        return .success
    }

    func deleteLine(deletion: ConflictSafeLineDeletion) async throws -> ConflictSafeWriteResult {
        tasks.removeAll { $0.sourceFileURL == deletion.fileURL && $0.sourceLineNumber == deletion.lineNumber }
        
        var updated: [TaskItem] = []
        for task in tasks {
            if task.sourceFileURL == deletion.fileURL && task.sourceLineNumber > deletion.lineNumber {
                let shiftedTask = TaskItem(
                    id: task.stableID ?? "\(task.sourceFileURL.path)#\(task.sourceLineNumber - 1)",
                    stableID: task.stableID,
                    rawLine: task.rawLine,
                    displayDescription: task.displayDescription,
                    projectTitle: task.projectTitle,
                    sourceFileURL: task.sourceFileURL,
                    sourceLineNumber: task.sourceLineNumber - 1,
                    sourceLineHash: task.sourceLineHash,
                    sourceFileModificationDate: task.sourceFileModificationDate,
                    isCompletedCheckbox: task.isCompletedCheckbox,
                    explicitStatus: task.explicitStatus,
                    effectiveStatus: task.effectiveStatus,
                    scheduledDate: task.scheduledDate,
                    scheduledTimeWindow: task.scheduledTimeWindow,
                    scheduledTimeBlock: task.scheduledTimeBlock,
                    rolledCount: task.rolledCount,
                    isRolled: task.isRolled,
                    priority: task.priority,
                    estimate: task.estimate,
                    warnings: task.warnings,
                    isGeneralTask: task.isGeneralTask
                )
                updated.append(shiftedTask)
            } else {
                updated.append(task)
            }
        }
        tasks = updated
        return .success
    }

    func fileModificationDate(for fileURL: URL) async throws -> Date? {
        Date(timeIntervalSince1970: 100)
    }

    func readContents(of fileURL: URL) async throws -> String {
        let diskContents = try String(contentsOf: fileURL, encoding: .utf8)
        guard diskContents.isEmpty else { return diskContents }
        let inMemoryLines = tasks
            .filter { $0.sourceFileURL.standardizedFileURL == fileURL.standardizedFileURL }
            .sorted { $0.sourceLineNumber < $1.sourceLineNumber }
            .map(\.rawLine)
        return inMemoryLines.isEmpty ? diskContents : inMemoryLines.joined(separator: "\n")
    }

    func readFrontmatterPalette(for noteURL: URL) async throws -> ProjectPalette {
        .none
    }

    func ensureVaultStructure(at rootURL: URL) async throws {}

    func ensureFileExists(at fileURL: URL) async throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try "".write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    func createProjectFiles(named name: String) async throws {
        createdProjectNames.append(name)
    }

    func renameProjectFiles(from sourceName: String, to destinationName: String) async throws -> ConflictSafeWriteResult {
        renamedProjects.append((sourceName, destinationName))
        return .success
    }

    func deleteProjectFiles(named sourceName: String, reassigningTasksTo destinationName: String) async throws -> ConflictSafeWriteResult {
        deletedProjects.append((sourceName, destinationName))
        return .success
    }

    func appendTaskLinesAtomically(_ appends: [TaskLedgerBatchAppend]) async throws {
        batchAppendCallCount += 1
        batchAppends.append(appends)
        if case .throwError = mode {
            throw CocoaError(.fileWriteOutOfSpace)
        }

        for append in appends {
            let directoryURL = append.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let existingContents = FileManager.default.fileExists(atPath: append.fileURL.path)
                ? try String(contentsOf: append.fileURL, encoding: .utf8)
                : ""
            let separator = existingContents.isEmpty || existingContents.hasSuffix("\n") ? "" : "\n"
            let updatedContents = existingContents + separator + append.lines.joined(separator: "\n") + "\n"
            try updatedContents.write(to: append.fileURL, atomically: true, encoding: .utf8)
        }
    }

    func overwriteFile(at fileURL: URL, with contents: String) async throws {
        overwriteCallCount += 1
        if case .throwError = mode {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try contents.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let lines = contents.components(separatedBy: .newlines)
        var newTasks: [TaskItem] = []
        for (lineNumber, line) in lines.enumerated() {
            let existingInFile = tasks.first { $0.sourceFileURL == fileURL }
            let projectTitle = existingInFile?.projectTitle ?? "General"
            let isGeneral = existingInFile?.isGeneralTask ?? (projectTitle == "General")
            
            if let task = parser.parseTaskLine(
                rawLine: line,
                fileURL: fileURL,
                lineNumber: lineNumber,
                fileModificationDate: Date(timeIntervalSince1970: 100),
                projectTitle: projectTitle,
                isGeneralTask: isGeneral
            ) {
                newTasks.append(task)
            }
        }
        var updated = tasks.filter { $0.sourceFileURL != fileURL }
        updated.append(contentsOf: newTasks)
        tasks = updated
    }

    nonisolated func flush() {
        flushCounter.increment()
    }
}

extension XCTestCase {
    func makeTemporaryDirectory(file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NextTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func makeTask(
        rawLine: String,
        fileURL: URL,
        lineNumber: Int = 0,
        projectTitle: String = "General",
        fileModificationDate: Date? = Date(timeIntervalSince1970: 10),
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> TaskItem {
        let parser = MarkdownTaskParser()
        return try XCTUnwrap(
            parser.parseTaskLine(
                rawLine: rawLine,
                fileURL: fileURL,
                lineNumber: lineNumber,
                fileModificationDate: fileModificationDate,
                projectTitle: projectTitle,
                isGeneralTask: projectTitle == "General"
            ),
            file: file,
            line: line
        )
    }

    func waitForAsyncStoreWork() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
    }
}
