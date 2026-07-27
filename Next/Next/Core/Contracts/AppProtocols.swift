import Foundation

@MainActor
protocol VaultAccessing: AnyObject {
    func restoreBookmarkedVaultIfAvailable()
    func linkWorkspaceFolder(at url: URL)
    func reloadVaultContents()
    func flush()
}

@MainActor
protocol WorkspaceStateApplying: AnyObject {
    var currentTasks: [TaskItem] { get }
    var currentTaskRoutes: [ProjectVaultRoute] { get }
    var currentGeneralTasksURL: URL? { get }
    var currentRootFolderURL: URL? { get }

    func task(for id: TaskItem.ID) -> TaskItem?
    func applyLinkedVault(rootURL: URL)
    func clearLinkedVault()
    func applyVaultSnapshot(tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL)
    func applyOptimisticTasks(_ tasks: [TaskItem])
    func emitBanner(_ message: String)
    func revertLatestTransaction(dueTo error: Error)
    func pushTransaction(for taskIDs: [TaskItem.ID])
    func pruneTransactionStack()
    func reloadVaultContents()
}

@MainActor
protocol TaskMutating: AnyObject {
    func scheduleTask(_ task: TaskItem, on date: String, timeWindow: String)
    func completeTask(_ task: TaskItem)
    func toggleTaskCompletion(_ task: TaskItem)
    func updateTaskDescription(_ task: TaskItem, newDescription: String)
    func updateTaskScheduledDate(_ task: TaskItem, newScheduledDate: String?)
    func setPriority(_ task: TaskItem, priority: TaskPriority?)
    func setEstimate(_ task: TaskItem, estimate: TimeInterval?)
    func deleteTask(taskID: TaskItem.ID)
    func moveTask(_ task: TaskItem, toProject projectTitle: String)
    func assignDate(_ task: TaskItem, date: String)
    func createTask(
        description: String,
        projectTitle: String?,
        scheduledDate: String?,
        scheduledTimeWindow: String?
    )
    func appendAIContext(_ text: String, matching prompt: String)
    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?)
    func injectTasks(_ linesByProject: [String: [String]]) async throws
    func toggleCompletion(for block: ScheduleBlock)
    func updateTaskInterval(for block: ScheduleBlock, to newInterval: TimeIntervalBlock)
    func updateProjectColor(for projectTitle: String, to newPalette: ProjectPalette)
    func updateTaskProperties(for block: ScheduleBlock, newDescription: String, newDate: String?, newInterval: TimeIntervalBlock?)
    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int)
    func removeTaskTiming(for block: ScheduleBlock)
    func applyBatch(_ requests: [BatchTaskMutationRequest])
    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult
}

extension TaskMutating {
    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult {
        applyBatch(requests)
        return .success
    }
}

nonisolated struct BatchTaskMutationRequest: Sendable {
    let task: TaskItem
    let updatedLine: String
    let isCompletedCheckbox: Bool
    let explicitStatus: TaskLifecycleStatus?
    let effectiveStatus: TaskLifecycleStatus
    let scheduledDate: String?
    let scheduledTimeWindow: String?
    let scheduledTimeBlock: TimeIntervalBlock?
    let rolledCount: Int?
    let isRolled: Bool
    let priority: TaskPriority?
    let estimate: TimeInterval?

    init(
        task: TaskItem,
        updatedLine: String,
        isCompletedCheckbox: Bool,
        explicitStatus: TaskLifecycleStatus?,
        effectiveStatus: TaskLifecycleStatus,
        scheduledDate: String?,
        scheduledTimeWindow: String?,
        scheduledTimeBlock: TimeIntervalBlock?,
        rolledCount: Int?,
        isRolled: Bool,
        priority: TaskPriority? = nil,
        estimate: TimeInterval? = nil
    ) {
        self.task = task
        self.updatedLine = updatedLine
        self.isCompletedCheckbox = isCompletedCheckbox
        self.explicitStatus = explicitStatus
        self.effectiveStatus = effectiveStatus
        self.scheduledDate = scheduledDate
        self.scheduledTimeWindow = scheduledTimeWindow
        self.scheduledTimeBlock = scheduledTimeBlock
        self.rolledCount = rolledCount
        self.isRolled = isRolled
        self.priority = priority ?? task.priority
        self.estimate = estimate ?? task.estimate
    }
}

@MainActor
protocol BookmarkStoring: AnyObject {
    func restoreBookmarkedVaultIfAvailable(state: WorkspaceStateApplying, worker: any VaultWorkering, scheduler: any RolloverScheduling)
    func linkWorkspaceFolder(at url: URL, state: WorkspaceStateApplying, worker: any VaultWorkering, scheduler: any RolloverScheduling)
    func stopAccessingActiveVault()
}

@MainActor
protocol AIWorkspaceRouting: AnyObject {
    var projectTitles: [String] { get }
    var aiRoutableTasks: [TaskItem] { get }
    var stagingBacklogTasks: [TaskItem] { get }
    var scheduledBlocksByDate: [String: [ScheduleBlock]] { get }
    func defaultStagingVisibleDates() -> [String]
    func appendAIContext(_ text: String, matching prompt: String)
    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?)
    func injectApprovedTasks(_ linesByProject: [String: [String]]) async throws
    func ensureProjectExists(named name: String) async throws -> String
    func rebuildDerivedState()
    func emitBanner(_ message: String)
    func completeTask(_ task: TaskItem)
    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult
}

nonisolated protocol MarkdownTaskParsing: Sendable {
    func parseTaskLine(
        rawLine: String,
        fileURL: URL,
        lineNumber: Int,
        fileModificationDate: Date?,
        projectTitle: String,
        isGeneralTask: Bool
    ) -> TaskItem?

    func sanitizedCheckboxLine(from rawLine: String) -> String?
    func sanitizedTaskLine(from rawLine: String, stableID: String) -> String?
    func stableID(from rawLine: String) -> String?
    func generalTransferLine(from rawLine: String) -> String?
    func removingToken(named tokenName: String, in rawLine: String) -> String
    func upsertingToken(named tokenName: String, value: String, in rawLine: String) -> String
}

nonisolated enum VaultFileAvailabilityError: Error, LocalizedError, Sendable {
    case downloadTimedOut(URL)
    case unavailable(URL)

    var errorDescription: String? {
        switch self {
        case .downloadTimedOut(let url):
            return "\(url.lastPathComponent) is still downloading from iCloud."
        case .unavailable(let url):
            return "\(url.lastPathComponent) is unavailable in iCloud."
        }
    }
}

nonisolated enum UbiquitousItemStatus: Sendable {
    case notUbiquitous
    case current
    case notDownloaded
    case downloading
    case unavailable
}

nonisolated protocol UbiquitousItemManaging: Sendable {
    func status(for url: URL) throws -> UbiquitousItemStatus
    func startDownloading(at url: URL) throws
}

nonisolated struct SystemUbiquitousItemManager: UbiquitousItemManaging {
    func status(for url: URL) throws -> UbiquitousItemStatus {
        let values = try url.resourceValues(forKeys: [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ])
        guard values.isUbiquitousItem == true else { return .notUbiquitous }

        switch values.ubiquitousItemDownloadingStatus {
        case URLUbiquitousItemDownloadingStatus.current,
             URLUbiquitousItemDownloadingStatus.downloaded:
            return .current
        case URLUbiquitousItemDownloadingStatus.notDownloaded:
            return .notDownloaded
        case nil:
            return .unavailable
        default:
            return .downloading
        }
    }

    func startDownloading(at url: URL) throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }
}

nonisolated protocol AIProviding {
    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse
}

nonisolated protocol DateProviding: Sendable {
    var now: Date { get }
}

nonisolated struct SystemDateProvider: DateProviding {
    var now: Date { Date() }
}

nonisolated protocol CalendarProviding: Sendable {
    var calendar: Calendar { get }
}

nonisolated struct SystemCalendarProvider: CalendarProviding {
    var calendar: Calendar { Calendar.current }
}

nonisolated protocol FileManaging: AnyObject {
    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any]
    func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions
    ) throws -> [URL]
    func fileExists(atPath path: String) -> Bool
    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws
    func stringContents(of url: URL) throws -> String
    func writeString(_ string: String, to url: URL, atomically useAuxiliaryFile: Bool) throws
    func removeItem(at url: URL) throws
    func dataContents(of url: URL) throws -> Data
    func writeData(_ data: Data, to url: URL, atomically: Bool) throws
}

nonisolated extension FileManaging {
    func dataContents(of url: URL) throws -> Data {
        try Data(contentsOf: url, options: [.mappedIfSafe])
    }

    func writeData(_ data: Data, to url: URL, atomically: Bool) throws {
        try data.write(to: url, options: atomically ? .atomic : [])
    }
}

nonisolated extension FileManager: FileManaging {
    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try createDirectory(at: url, withIntermediateDirectories: createIntermediates, attributes: nil)
    }

    func stringContents(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func writeString(_ string: String, to url: URL, atomically useAuxiliaryFile: Bool) throws {
        try string.write(to: url, atomically: useAuxiliaryFile, encoding: .utf8)
    }
}

nonisolated enum VaultBookmarkError: Error, LocalizedError, Sendable {
    case missingBookmark
    case staleBookmark
    case securityScopeDenied

    var errorDescription: String? {
        switch self {
        case .missingBookmark:
            return "No linked vault bookmark was found."
        case .staleBookmark:
            return "The linked vault bookmark expired and needs to be reauthorized."
        case .securityScopeDenied:
            return "The linked vault could not be accessed."
        }
    }
}

nonisolated protocol BookmarkResolving: AnyObject {
    func resolvedVaultURL() throws -> URL
}

nonisolated protocol SecurityScopeManaging: AnyObject {
    func startAccessing(_ url: URL) -> Bool
    func stopAccessing(_ url: URL)
}

nonisolated final class SystemSecurityScopeManager: SecurityScopeManaging {
    func startAccessing(_ url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    func stopAccessing(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}

nonisolated protocol FileCoordinating: AnyObject {
    func coordinateRead<T>(at url: URL, block: (URL) throws -> T) throws -> T
    func coordinateWrite<T>(at url: URL, block: (URL) throws -> T) throws -> T
}

nonisolated final class SystemFileCoordinator: FileCoordinating {
    func coordinateRead<T>(at url: URL, block: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, Error>?

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            result = Result { try block(coordinatedURL) }
        }

        if let coordinationError {
            throw coordinationError
        }

        switch result {
        case .success(let value):
            return value
        case .failure(let error):
            throw error
        case nil:
            throw CocoaError(.fileReadUnknown)
        }
    }

    func coordinateWrite<T>(at url: URL, block: (URL) throws -> T) throws -> T {
        let coordinator: NSFileCoordinator
        if let presenter = VaultFilePresenterRegistry.shared.presenter(for: url) {
            coordinator = NSFileCoordinator(filePresenter: presenter)
        } else {
            coordinator = NSFileCoordinator()
        }
        var coordinationError: NSError?
        var result: Result<T, Error>?

        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            result = Result { try block(coordinatedURL) }
        }

        if let coordinationError {
            throw coordinationError
        }

        switch result {
        case .success(let value):
            return value
        case .failure(let error):
            throw error
        case nil:
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

protocol VaultWorkering: AnyObject {
    func loadSnapshotAndParse(rootURL: URL) async throws -> (tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL)
    func writeMutation(mutation: ConflictSafeLineMutation) async throws -> ConflictSafeWriteResult
    func writeMutationsAtomically(_ mutations: [ConflictSafeLineMutation]) async throws -> ConflictSafeWriteResult
    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion]
    ) async throws -> ConflictSafeWriteResult
    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) async throws -> ConflictSafeWriteResult
    func deleteLine(deletion: ConflictSafeLineDeletion) async throws -> ConflictSafeWriteResult
    func fileModificationDate(for fileURL: URL) async throws -> Date?
    func readContents(of fileURL: URL) async throws -> String
    func ensureVaultStructure(at rootURL: URL) async throws
    func ensureFileExists(at fileURL: URL) async throws
    func createProjectFiles(named name: String) async throws
    func appendTaskLinesAtomically(_ appends: [TaskLedgerBatchAppend]) async throws
    func readFrontmatterPalette(for noteURL: URL) async throws -> ProjectPalette
    func overwriteFile(at fileURL: URL, with contents: String) async throws
    func overwriteFile(at fileURL: URL, with contents: String, expectedContents: String) async throws -> ConflictSafeWriteResult
    func flush()
}

extension VaultWorkering {
    /// Compatibility implementation for lightweight test doubles. BackgroundVaultWorker
    /// overrides this with the real staged transaction implementation.
    func writeMutationsAtomically(_ mutations: [ConflictSafeLineMutation]) async throws -> ConflictSafeWriteResult {
        for mutation in mutations {
            if case .conflict = try await writeMutation(mutation: mutation) { return .conflict }
        }
        return .success
    }

    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion] = []
    ) async throws -> ConflictSafeWriteResult {
        if case .conflict = try await writeMutationsAtomically(mutations) { return .conflict }
        for deletion in deletions {
            if case .conflict = try await deleteLine(deletion: deletion) { return .conflict }
        }
        try await appendTaskLinesAtomically(appends)
        return .success
    }

    func overwriteFile(at fileURL: URL, with contents: String, expectedContents: String) async throws -> ConflictSafeWriteResult {
        try await overwriteFile(at: fileURL, with: contents)
        return .success
    }
}

protocol VaultFilePresentationManaging: AnyObject {
    func present(ledgerURLs: Set<URL>, eventHandler: @escaping (VaultFilePresentationEvent) -> Void)
    func stopPresenting()
}

nonisolated enum VaultFilePresentationEvent: Sendable {
    case changed(URL)
    case moved(from: URL, to: URL)
    case deleted(URL)
}

nonisolated protocol ConflictSafeWriting: Sendable {
    func replaceLine(_ mutation: ConflictSafeLineMutation) throws -> ConflictSafeWriteResult
    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation]) throws -> ConflictSafeWriteResult
    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation], inVault rootURL: URL) throws -> ConflictSafeWriteResult
    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion],
        inVault rootURL: URL
    ) throws -> ConflictSafeWriteResult
    func deleteLine(_ deletion: ConflictSafeLineDeletion) throws -> ConflictSafeWriteResult
    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) throws -> ConflictSafeWriteResult
}

nonisolated extension ConflictSafeWriting {
    /// Test doubles which only model single-line writes retain source compatibility. Production
    /// uses VaultWriter's staged implementation below; callers must not rely on this fallback
    /// for persistence semantics.
    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation]) throws -> ConflictSafeWriteResult {
        for mutation in mutations {
            if case .conflict = try replaceLine(mutation) { return .conflict }
        }
        return .success
    }

    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation], inVault rootURL: URL) throws -> ConflictSafeWriteResult {
        try replaceLinesAtomically(mutations)
    }

    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion] = [],
        inVault rootURL: URL
    ) throws -> ConflictSafeWriteResult {
        if case .conflict = try replaceLinesAtomically(mutations, inVault: rootURL) { return .conflict }
        for deletion in deletions {
            if case .conflict = try deleteLine(deletion) { return .conflict }
        }
        return .success
    }
}

@MainActor
protocol RolloverScheduling: AnyObject {
    func schedule(_ handler: @escaping @MainActor () -> Void)
    func invalidate()
}

// MARK: - Pass 8: Local Notifications & Focus Mode Filter Intent

import UserNotifications
import AppIntents

final class LocalNotificationService: @unchecked Sendable {
    static let shared = LocalNotificationService()

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func scheduleNotification(for task: TaskItem) {
        guard !task.isCompletedCheckbox, task.effectiveStatus != .completed else {
            removeNotification(for: task.id)
            return
        }
        guard let dateStr = task.scheduledDate else { return }

        let content = UNMutableNotificationContent()
        content.title = task.displayDescription
        content.body = "Scheduled for today in project '\(task.projectTitle)'"
        content.sound = .default

        let components = dateStr.components(separatedBy: "-")
        guard components.count == 3,
              let year = Int(components[0]),
              let month = Int(components[1]),
              let day = Int(components[2]) else { return }

        var dateComponents = DateComponents()
        dateComponents.year = year
        dateComponents.month = month
        dateComponents.day = day
        dateComponents.hour = 9

        if let timeWindow = task.scheduledTimeWindow {
            let parts = timeWindow.components(separatedBy: "-")
            if let startTime = parts.first {
                let timeParts = startTime.components(separatedBy: ":")
                if timeParts.count == 2, let h = Int(timeParts[0]), let m = Int(timeParts[1]) {
                    dateComponents.hour = h
                    dateComponents.minute = m
                }
            }
        }

        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
        let request = UNNotificationRequest(identifier: task.id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    func removeNotification(for taskID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [taskID])
    }
}

struct NextFocusFilterIntent: SetFocusFilterIntent, Sendable {
    static var title: LocalizedStringResource = "Set Active Focus Project"
    static var description = IntentDescription("Filters visible Next tasks to a specific project when a Focus mode is enabled.")

    @Parameter(title: "Project Title")
    var targetProject: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Focus Filter: \(targetProject ?? "All Projects")",
            subtitle: "Filters Next task views"
        )
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(
                name: .nextFocusFilterDidChange,
                object: targetProject
            )
        }
        return .result()
    }
}

extension Notification.Name {
    static let nextFocusFilterDidChange = Notification.Name("next.focusFilterDidChange")
}
