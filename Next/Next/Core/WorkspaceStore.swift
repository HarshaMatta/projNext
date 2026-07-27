import Combine
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor
final class WorkspaceStore: ObservableObject, VaultAccessing, WorkspaceStateApplying, AIWorkspaceRouting {
    enum VaultAvailabilityState: Equatable {
        case available
        case downloading(fileName: String)
        case unavailable(fileName: String)
        case deletedExternally(fileName: String)
    }

    @Published var isInitialized = false
    @Published private(set) var rootFolderURL: URL?
    @Published private(set) var projectTaskGroups: [ProjectTaskGroup] = []
    @Published private(set) var bannerMessage: String?
    @Published private(set) var projectRoutes: [ProjectVaultRoute] = []
    @Published private(set) var cachedStagingGroups: [StagingTaskGroup] = []
    @Published private(set) var scheduledBlocksByDate: [String: [ScheduleBlock]] = [:]
    @Published private(set) var isSyncing = false
    @Published private(set) var vaultAvailabilityState: VaultAvailabilityState = .available

    private let parser: any MarkdownTaskParsing
    private let worker: any VaultWorkering
    private let rolloverScheduler: any RolloverScheduling
    private let bookmarkStorage: any BookmarkStoring
    private let projectionBuilder: WorkspaceProjectionBuilder
    private let filePresenterManager: any VaultFilePresentationManaging
    private var transactionStack = OptimisticTaskTransactionStack()
    private var mutationServiceOverride: (any TaskMutating)?

    private var tasksByID: [TaskItem.ID: TaskItem] = [:]
    private var stagingTasksByDateIndex: [String: [TaskItem]] = [:]
    private(set) var stagingBacklogTasks: [TaskItem] = []
    private var generalTasksURL: URL?

    private lazy var defaultMutationService: any TaskMutating = TaskMutationService(
        state: self,
        parser: parser,
        worker: worker
    )

    private var taskMutationService: any TaskMutating {
        mutationServiceOverride ?? defaultMutationService
    }

    var currentTasks: [TaskItem] {
        Array(tasksByID.values)
    }

    var currentTaskRoutes: [ProjectVaultRoute] {
        projectRoutes
    }

    var currentGeneralTasksURL: URL? {
        generalTasksURL
    }

    var currentRootFolderURL: URL? {
        rootFolderURL
    }

    var projectTitles: [String] {
        projectionBuilder.projectTitles(from: projectRoutes)
    }

    var projects: [ProjectVaultRoute] {
        projectRoutes
    }

    var aiRoutableTasks: [TaskItem] {
        currentTasks
    }

    init(
        parser: (any MarkdownTaskParsing)? = nil,
        worker: (any VaultWorkering)? = nil,
        writer: (any ConflictSafeWriting)? = nil,
        rolloverScheduler: (any RolloverScheduling)? = nil,
        bookmarkStorage: (any BookmarkStoring)? = nil,
        projectionBuilder: WorkspaceProjectionBuilder = WorkspaceProjectionBuilder(),
        filePresenterManager: (any VaultFilePresentationManaging)? = nil,
        taskMutationService: (any TaskMutating)? = nil
    ) {
        self.parser = parser ?? MarkdownTaskParser()
        self.worker = worker ?? BackgroundVaultWorker(writer: writer ?? VaultWriter())
        self.rolloverScheduler = rolloverScheduler ?? MidnightRolloverScheduler()
        self.bookmarkStorage = bookmarkStorage ?? BookmarkStorageService()
        self.projectionBuilder = projectionBuilder
        self.filePresenterManager = filePresenterManager ?? VaultFilePresenterManager()
        self.mutationServiceOverride = taskMutationService
        // Force evaluation of lazy defaultMutationService to populate TaskMutationService.shared safely on launch
        _ = defaultMutationService
        
        #if os(macOS)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLifecycleFlush),
            name: NSApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLifecycleFlush),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        #endif
    }

    deinit {
        filePresenterManager.stopPresenting()
    }

    func restoreBookmarkedVaultIfAvailable() {
        bookmarkStorage.restoreBookmarkedVaultIfAvailable(
            state: self,
            worker: worker,
            scheduler: rolloverScheduler
        )
    }

    func linkWorkspaceFolder(at url: URL) {
        bookmarkStorage.linkWorkspaceFolder(
            at: url,
            state: self,
            worker: worker,
            scheduler: rolloverScheduler
        )
    }

    private var activeReloadTask: Task<Void, Never>?

    func reloadVaultContents() {
        guard let rootFolderURL else {
            isInitialized = false
            return
        }

        activeReloadTask?.cancel()
        isSyncing = true

        activeReloadTask = Task(priority: .background) { @MainActor in
            defer { self.isSyncing = false }
            do {
                try Task.checkCancellation()
                let result = try await worker.loadSnapshotAndParse(rootURL: rootFolderURL)
                guard !Task.isCancelled, self.rootFolderURL == rootFolderURL else { return }

                var paletteMapping: [String: ProjectPalette] = [:]
                for route in result.routes {
                    if let noteURL = route.noteURL {
                        if let palette = try? await worker.readFrontmatterPalette(for: noteURL), palette != .none {
                            paletteMapping[route.title] = palette
                        }
                    }
                }
                ProjectAccentCatalog.shared.replaceCatalog(paletteMapping)

                applyVaultSnapshot(
                    tasks: result.tasks,
                    routes: result.routes,
                    generalTasksURL: result.generalTasksURL
                )
                vaultAvailabilityState = .available
            } catch is CancellationError {
                // Reload was superseded by a newer reload — no action needed
            } catch let error as VaultFileAvailabilityError {
                switch error {
                case .downloadTimedOut(let url):
                    vaultAvailabilityState = .downloading(fileName: url.lastPathComponent)
                    emitBanner("Vault file is still downloading from iCloud: \(url.lastPathComponent)")
                case .unavailable(let url):
                    vaultAvailabilityState = .unavailable(fileName: url.lastPathComponent)
                    emitBanner("Vault file is unavailable from iCloud: \(url.lastPathComponent)")
                }
            } catch {
                emitBanner("Unable to refresh vault")
            }
        }
    }

    func task(for id: TaskItem.ID) -> TaskItem? {
        tasksByID[id]
    }

    func scheduledTask(for date: String, hour: Int) -> TaskItem? {
        guard let block = scheduledBlocksByDate[date]?.first(where: { $0.interval.startHour == hour }) else {
            return nil
        }

        return tasksByID[block.id]
    }

    func scheduleTask(_ task: TaskItem, on date: String, timeWindow: String) {
        taskMutationService.scheduleTask(task, on: date, timeWindow: timeWindow)
    }

    func completeTask(_ task: TaskItem) {
        taskMutationService.completeTask(task)
    }

    func toggleTaskCompletion(_ task: TaskItem) {
        taskMutationService.toggleTaskCompletion(task)
    }

    func toggleTaskCompletion(taskID: TaskItem.ID) {
        guard let task = tasksByID[taskID] else { return }
        taskMutationService.toggleTaskCompletion(task)
    }

    func toggleCompletion(for block: ScheduleBlock) {
        taskMutationService.toggleCompletion(for: block)
    }

    func updateTaskInterval(for block: ScheduleBlock, to newInterval: TimeIntervalBlock) {
        taskMutationService.updateTaskInterval(for: block, to: newInterval)
    }

    func updateTaskDescription(_ task: TaskItem, newDescription: String) {
        taskMutationService.updateTaskDescription(task, newDescription: newDescription)
    }

    func updateTaskDescription(taskID: TaskItem.ID, newDescription: String) {
        guard let task = tasksByID[taskID] else { return }
        taskMutationService.updateTaskDescription(task, newDescription: newDescription)
    }

    func updateTaskScheduledDate(_ task: TaskItem, newScheduledDate: String?) {
        taskMutationService.updateTaskScheduledDate(task, newScheduledDate: newScheduledDate)
    }

    func deleteTask(taskID: TaskItem.ID) {
        taskMutationService.deleteTask(taskID: taskID)
    }

    func moveTask(_ task: TaskItem, toProject projectTitle: String) {
        taskMutationService.moveTask(task, toProject: projectTitle)
    }

    func assignDate(_ task: TaskItem, date: String) {
        taskMutationService.assignDate(task, date: date)
    }

    func createTask(description: String, projectTitle: String?, scheduledDate: String?) {
        taskMutationService.createTask(
            description: description,
            projectTitle: projectTitle,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: nil
        )
    }

    func createScheduledTask(
        description: String,
        projectTitle: String?,
        scheduledDate: String,
        timeWindow: String
    ) {
        taskMutationService.createTask(
            description: description,
            projectTitle: projectTitle,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: timeWindow
        )
    }

    func applyBatch(_ requests: [BatchTaskMutationRequest]) {
        taskMutationService.applyBatch(requests)
    }

    func ensureProjectExists(named name: String) async throws -> String {
        let normalizedName = name.normalizedWhitespace()
        guard !normalizedName.isEmpty else { return normalizedName }

        if let existingRoute = projectRoutes.first(where: {
            $0.title.caseInsensitiveCompare(normalizedName) == .orderedSame
        }) {
            return existingRoute.title
        }

        try await worker.createProjectFiles(named: normalizedName)
        return normalizedName
    }

    func defaultStagingVisibleDates() -> [String] {
        projectionBuilder.defaultStagingVisibleDates()
    }

    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int) {
        let tasks = group.tasks
        guard fromOffsets.allSatisfy({ $0 >= 0 && $0 < tasks.count }) else { return }
        guard toOffset >= 0 && toOffset <= tasks.count else { return }
        guard let fileURL = tasks.first?.sourceFileURL else { return }
        
        var reorderedTasks = tasks
        reorderedTasks.move(fromOffsets: fromOffsets, toOffset: toOffset)
        
        let lineNumbers = tasks.map { $0.sourceLineNumber }
        
        // Optimistic UI update
        var updatedTasks = currentTasks
        let taskIDsInGroup = tasks.map { $0.id }
        let indicesInCurrentTasks = taskIDsInGroup.compactMap { id in
            updatedTasks.firstIndex(where: { $0.id == id })
        }
        if indicesInCurrentTasks.count == tasks.count {
            var newTasksInGroup = tasks
            newTasksInGroup.move(fromOffsets: fromOffsets, toOffset: toOffset)
            
            // Assign new line numbers to match their reordered positions
            for idx in 0..<newTasksInGroup.count {
                let originalTask = newTasksInGroup[idx]
                let updatedTask = TaskItem(
                    id: originalTask.id,
                    stableID: originalTask.stableID,
                    rawLine: originalTask.rawLine,
                    displayDescription: originalTask.displayDescription,
                    projectTitle: originalTask.projectTitle,
                    sourceFileURL: originalTask.sourceFileURL,
                    sourceLineNumber: lineNumbers[idx],
                    sourceLineHash: originalTask.sourceLineHash,
                    sourceFileModificationDate: originalTask.sourceFileModificationDate,
                    isCompletedCheckbox: originalTask.isCompletedCheckbox,
                    explicitStatus: originalTask.explicitStatus,
                    effectiveStatus: originalTask.effectiveStatus,
                    scheduledDate: originalTask.scheduledDate,
                    scheduledTimeWindow: originalTask.scheduledTimeWindow,
                    scheduledTimeBlock: originalTask.scheduledTimeBlock,
                    rolledCount: originalTask.rolledCount,
                    isRolled: originalTask.isRolled,
                    priority: originalTask.priority,
                    estimate: originalTask.estimate,
                    warnings: originalTask.warnings,
                    isGeneralTask: originalTask.isGeneralTask
                )
                newTasksInGroup[idx] = updatedTask
            }
            
            for (idx, originalIndex) in indicesInCurrentTasks.enumerated() {
                updatedTasks[originalIndex] = newTasksInGroup[idx]
            }
            applyOptimisticTasks(updatedTasks)
        }
        
        Task(priority: .background) { @MainActor in
            do {
                let contents = try await worker.readContents(of: fileURL)
                var lines = contents.components(separatedBy: .newlines)
                
                let maxLineNumber = lineNumbers.max() ?? 0
                while lines.count <= maxLineNumber {
                    lines.append("")
                }
                
                for i in 0..<reorderedTasks.count {
                    let targetLineNumber = lineNumbers[i]
                    let task = reorderedTasks[i]
                    if targetLineNumber < lines.count {
                        lines[targetLineNumber] = task.rawLine
                    }
                }
                
                let newContents = lines.joined(separator: "\n")
                try await worker.overwriteFile(at: fileURL, with: newContents)
                reloadVaultContents()
            } catch {
                emitBanner("Unable to reorder tasks")
            }
        }
    }



    func updateProjectColor(for projectTitle: String, to newPalette: ProjectPalette) {
        taskMutationService.updateProjectColor(for: projectTitle, to: newPalette)
    }

    func appendAIContext(_ text: String, matching prompt: String) {
        taskMutationService.appendAIContext(text, matching: prompt)
    }

    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?) {
        taskMutationService.injectApprovedTask(
            line,
            matching: prompt,
            preferredProjectTitle: preferredProjectTitle
        )
    }

    func injectApprovedTasks(_ linesByProject: [String: [String]]) async throws {
        try await taskMutationService.injectTasks(linesByProject)
    }

    func rebuildDerivedState() {
        reloadVaultContents()
    }

    func applyLinkedVault(rootURL: URL) {
        if rootFolderURL != rootURL {
            filePresenterManager.stopPresenting()
        }
        rootFolderURL = rootURL
    }

    func clearLinkedVault() {
        filePresenterManager.stopPresenting()
        rootFolderURL = nil
        generalTasksURL = nil
        projectRoutes = []
        applyOptimisticTasks([])
        isInitialized = false
    }

    func applyVaultSnapshot(tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        self.generalTasksURL = generalTasksURL
        projectRoutes = routes
        applyProjection(projectionBuilder.build(from: tasks))
        isInitialized = true
        presentLoadedLedgers()
    }

    func applyOptimisticTasks(_ tasks: [TaskItem]) {
        applyProjection(projectionBuilder.build(from: tasks))
    }

    func handleVaultFilePresentationEvent(_ event: VaultFilePresentationEvent) {
        switch event {
        case .changed(let url): refreshExternallyChangedLedger(at: url)
        case .moved(let oldURL, let newURL): applyExternalLedgerMove(from: oldURL, to: newURL)
        case .deleted(let url): applyExternalLedgerDeletion(at: url)
        }
    }

    private func presentLoadedLedgers() {
        var urls = Set(projectRoutes.compactMap(\.tasksURL))
        if let generalTasksURL { urls.insert(generalTasksURL) }
        filePresenterManager.present(ledgerURLs: urls) { [weak self] event in
            Task { @MainActor in self?.handleVaultFilePresentationEvent(event) }
        }
    }

    private func refreshExternallyChangedLedger(at url: URL) {
        guard let descriptor = ledgerDescriptor(for: url) else { return }
        Task(priority: .background) { @MainActor in
            do {
                let contents = try await self.worker.readContents(of: descriptor.url)
                let modificationDate = try await self.worker.fileModificationDate(for: descriptor.url)
                guard self.ledgerDescriptor(for: descriptor.url) != nil else { return }
                let parsedTasks = contents.components(separatedBy: .newlines).enumerated().compactMap { index, line in
                    self.parser.parseTaskLine(rawLine: line, fileURL: descriptor.url, lineNumber: index, fileModificationDate: modificationDate, projectTitle: descriptor.projectTitle, isGeneralTask: descriptor.isGeneralTask)
                }
                self.applyExternalLedgerTasks(parsedTasks, replacing: descriptor.url)
                self.vaultAvailabilityState = .available
            } catch {
                self.emitBanner("Unable to refresh externally changed file: \(descriptor.url.lastPathComponent)")
            }
        }
    }

    private func applyExternalLedgerTasks(_ parsedTasks: [TaskItem], replacing fileURL: URL) {
        let existingTasks = currentTasks
        let existingIDs = Dictionary(uniqueKeysWithValues: existingTasks.map { (externalIdentity(for: $0), $0.id) })
        let reconciledTasks = parsedTasks.map { task in
            guard let existingID = existingIDs[externalIdentity(for: task)], existingID != task.id else { return task }
            return task.replacingID(with: existingID)
        }
        applyOptimisticTasks(existingTasks.filter { $0.sourceFileURL.standardizedFileURL != fileURL.standardizedFileURL } + reconciledTasks)
    }

    private func applyExternalLedgerMove(from oldURL: URL, to newURL: URL) {
        guard let descriptor = ledgerDescriptor(for: oldURL) else { return }
        let oldURL = oldURL.standardizedFileURL
        let newURL = newURL.standardizedFileURL
        applyOptimisticTasks(currentTasks.map { $0.sourceFileURL.standardizedFileURL == oldURL ? $0.replacingSourceFileURL(with: newURL) : $0 })
        if descriptor.isGeneralTask {
            generalTasksURL = newURL
        } else {
            projectRoutes = projectRoutes.map { route in
                route.tasksURL?.standardizedFileURL == oldURL ? ProjectVaultRoute(title: route.title, noteURL: route.noteURL, tasksURL: newURL) : route
            }
        }
        presentLoadedLedgers()
        refreshExternallyChangedLedger(at: newURL)
    }

    private func applyExternalLedgerDeletion(at url: URL) {
        guard let descriptor = ledgerDescriptor(for: url) else { return }
        let standardizedURL = url.standardizedFileURL
        applyOptimisticTasks(currentTasks.filter { $0.sourceFileURL.standardizedFileURL != standardizedURL })
        if descriptor.isGeneralTask {
            generalTasksURL = nil
        } else {
            projectRoutes = projectRoutes.map { route in
                route.tasksURL?.standardizedFileURL == standardizedURL ? ProjectVaultRoute(title: route.title, noteURL: route.noteURL, tasksURL: nil) : route
            }
        }
        presentLoadedLedgers()
        vaultAvailabilityState = .deletedExternally(fileName: standardizedURL.lastPathComponent)
        emitBanner("Vault file was deleted outside Next: \(standardizedURL.lastPathComponent)")
    }

    private func ledgerDescriptor(for url: URL) -> (url: URL, projectTitle: String, isGeneralTask: Bool)? {
        let standardizedURL = url.standardizedFileURL
        if generalTasksURL?.standardizedFileURL == standardizedURL { return (standardizedURL, "General", true) }
        guard let route = projectRoutes.first(where: { $0.tasksURL?.standardizedFileURL == standardizedURL }) else { return nil }
        return (standardizedURL, route.title, false)
    }

    private func externalIdentity(for task: TaskItem) -> String {
        task.stableID ?? "\(task.sourceFileURL.standardizedFileURL.path)#\(task.sourceLineNumber)"
    }

    func pushTransaction(for taskIDs: [TaskItem.ID]) {
        let records = taskIDs.map { id in
            TaskMutationRecord(taskID: id, previousTaskState: tasksByID[id])
        }
        transactionStack.push(records)
    }

    func pruneTransactionStack() {
        transactionStack.pruneAfterSuccess()
    }

    func revertLatestTransaction(dueTo error: Error) {
        guard let records = transactionStack.popRollbackTransaction() else { return }

        PaperMotion.perform(
            .spring(response: 0.38, dampingFraction: 0.75),
            reduceMotion: PaperMotion.systemReduceMotionEnabled
        ) {
            var updatedTasks = currentTasks
            for record in records {
                if let previousState = record.previousTaskState {
                    if let index = updatedTasks.firstIndex(where: { $0.id == record.taskID }) {
                        updatedTasks[index] = previousState
                    } else {
                        updatedTasks.append(previousState)
                    }
                } else {
                    updatedTasks.removeAll { $0.id == record.taskID }
                }
            }
            self.applyOptimisticTasks(updatedTasks)
            self.emitBanner(friendlyErrorMessage(for: error))
        }
    }

    private func friendlyErrorMessage(for error: Error) -> String {
        if let cocoaError = error as? CocoaError {
            switch cocoaError.code {
            case .fileNoSuchFile:
                return "File not found — your vault may have moved."
            case .fileWriteOutOfSpace:
                return "Disk full — unable to save changes."
            case .fileWriteVolumeReadOnly:
                return "Vault is read-only — unable to save changes."
            default:
                break
            }
        }
        return "Unable to save — your changes were reverted."
    }

    func emitBanner(_ message: String) {
        bannerMessage = message

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.bannerMessage == message {
                self.bannerMessage = nil
            }
        }
    }

    private func applyProjection(_ projection: WorkspaceProjection) {
        projectTaskGroups = projection.projectTaskGroups
        tasksByID = projection.tasksByID
        scheduledBlocksByDate = projection.scheduledBlocksByDate
        stagingTasksByDateIndex = projection.stagingTasksByDateIndex
        stagingBacklogTasks = projection.stagingBacklogTasks
        cachedStagingGroups = projection.cachedStagingGroups
    }

    func flush() {
        worker.flush()
    }

    #if os(macOS)
    @objc private func handleLifecycleFlush() {
        flush()
    }
    #endif
}
