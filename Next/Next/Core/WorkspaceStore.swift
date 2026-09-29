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
    @Published private(set) var availabilityModel: AvailabilityModel = .default
    /// A durable-in-process presentation request. The App Intent sets this via
    /// notification and the Schedule surface consumes it after navigation.
    @Published private(set) var isWeekPlanPreviewRequested = false

    private let parser: any MarkdownTaskParsing
    private let worker: any VaultWorkering
    private let rolloverScheduler: any RolloverScheduling
    private let bookmarkStorage: any BookmarkStoring
    private let projectionBuilder: WorkspaceProjectionBuilder
    private let filePresenterManager: any VaultFilePresentationManaging
    private var transactionStack = OptimisticTaskTransactionStack()
    private var mutationServiceOverride: (any TaskMutating)?
    private let liveActivityController = CurrentTaskLiveActivityController()

    private var tasksByID: [TaskItem.ID: TaskItem] = [:]
    private var stagingTasksByDateIndex: [String: [TaskItem]] = [:]
    private(set) var stagingBacklogTasks: [TaskItem] = []
    private var generalTasksURL: URL?
    private var nextAppWriteGeneration = 0
    private var appWrittenLedgerVersions: [URL: (generation: Int, contentHash: String)] = [:]
    private var pendingPresenterRefreshTasks: [URL: Task<Void, Never>] = [:]

    private lazy var defaultMutationService: any TaskMutating = TaskMutationService(
        state: self,
        parser: parser,
        worker: worker
    )

    private var taskMutationService: any TaskMutating {
        mutationServiceOverride ?? defaultMutationService
    }

    /// Returns all in-memory tasks in a deterministic, stable order.
    ///
    /// `tasksByID` is a `Dictionary`, whose `.values` iteration order is not
    /// guaranteed across mutations. Feeding a non-deterministic sequence into
    /// `WorkspaceProjectionBuilder.build(from:)` means that Swift's `sorted(by:)`
    /// can produce different results for equal-ranked tasks on each call — causing
    /// unrelated project groups to visually reorder whenever any task is mutated.
    ///
    /// The order here only normalizes the input; `WorkspaceProjectionBuilder`'s own
    /// `taskSortComparator` still governs the final display ordering.
    var currentTasks: [TaskItem] {
        Array(tasksByID.values).sorted(by: stableTaskOrder)
    }

    var allTasks: [TaskItem] {
        currentTasks
    }

    /// A total order over `TaskItem` that is strictly deterministic regardless of
    /// dictionary iteration order. Primary key: file path; secondary: line number;
    /// tertiary: stable ID (guarantees no tie is ever unresolved).
    private func stableTaskOrder(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        let lhsPath = lhs.sourceFileURL.standardizedFileURL.path
        let rhsPath = rhs.sourceFileURL.standardizedFileURL.path
        if lhsPath != rhsPath { return lhsPath < rhsPath }
        if lhs.sourceLineNumber != rhs.sourceLineNumber { return lhs.sourceLineNumber < rhs.sourceLineNumber }
        return lhs.id < rhs.id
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

    var schedulingAvailability: AvailabilityModel {
        availabilityModel
    }

    func externalCalendarBlocks(for dates: [String]) async -> [String: [ScheduleBlock]] {
        await SystemCalendarService.shared.fetchExternalCalendarBlocks(for: dates)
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
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatchScheduleRequested),
            name: .nextBatchScheduleRequested,
            object: nil
        )
        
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

    func seedSampleWorkspaceIfNeeded(in rootURL: URL) {
        let welcomeURL = rootURL.appendingPathComponent("Welcome.md")
        let tasksURL = rootURL.appendingPathComponent("General.tasks.md")

        Task { @MainActor in
            do {
                try await worker.ensureFileExists(at: welcomeURL)
                try await worker.ensureFileExists(at: tasksURL)

                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                let todayString = formatter.string(from: Date())
                let sampleContent = """
                - [ ] Try Next Walkthrough
                - [ ] Prepare demo [date: \(todayString)]
                - [ ] Break down my product launch into 3 subtasks
                """
                _ = try await worker.appendLine(sampleContent, to: tasksURL, expectedModificationDate: nil)
                self.reloadVaultContents()
            } catch {
                // Ignore seeding failures silently
            }
        }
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
                self.loadAvailabilitySettings(from: rootFolderURL)
                vaultAvailabilityState = .available

                if result.tasks.isEmpty && rootFolderURL.isFileURL && FileManager.default.fileExists(atPath: rootFolderURL.path) {
                    let welcomeFile = rootFolderURL.appendingPathComponent("Welcome.md")
                    if !FileManager.default.fileExists(atPath: welcomeFile.path) {
                        self.seedSampleWorkspaceIfNeeded(in: rootFolderURL)
                    }
                }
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

    func setTaskCompletion(_ task: TaskItem, isCompleted: Bool) {
        taskMutationService.setTaskCompletion(task, isCompleted: isCompleted)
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

    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult {
        try await taskMutationService.applyBatchAndWait(requests)
    }

    func queryTasks(_ query: TaskQuery) -> [TaskItem] {
        TaskQueryExecutor.query(aiRoutableTasks, matching: query)
    }

    /// Persist scheduling preferences through the coordinated vault worker. The
    /// read-then-expected-write protects a concurrently edited settings file.
    func saveAvailabilitySettings(_ model: AvailabilityModel) {
        guard let rootFolderURL else {
            emitBanner("Link a vault before saving availability settings")
            return
        }
        let settingsURL = VaultAvailabilitySettingsStore.settingsURL(for: rootFolderURL)
        let encoded = VaultAvailabilitySettingsStore.encoded(model)

        Task(priority: .userInitiated) { @MainActor in
            do {
                try await worker.ensureFileExists(at: settingsURL)
                let currentContents = try await worker.readContents(of: settingsURL)
                let result = try await worker.overwriteFile(
                    at: settingsURL,
                    with: encoded,
                    expectedContents: currentContents
                )
                guard case .success = result else {
                    loadAvailabilitySettings(from: rootFolderURL)
                    emitBanner("Availability settings changed elsewhere; reloaded without overwriting")
                    return
                }
                availabilityModel = model
                emitBanner("Availability settings saved")
            } catch {
                emitBanner("Unable to save availability settings")
            }
        }
    }

    func ensureProjectExists(named name: String) async throws -> String {
        let candidate = name.normalizedWhitespace()
        if candidate.caseInsensitiveCompare("General") == .orderedSame { return "General" }
        let normalizedName = try ProjectNameValidator.normalizedName(candidate)

        if let existingRoute = projectRoutes.first(where: {
            $0.title.caseInsensitiveCompare(normalizedName) == .orderedSame
        }) {
            return existingRoute.title
        }

        try await worker.createProjectFiles(named: normalizedName)
        if let rootFolderURL {
            let tasksURL = rootFolderURL
                .appendingPathComponent("01_Projects", isDirectory: true)
                .appendingPathComponent("\(normalizedName).tasks.md")
            ensureSessionProjectRoute(title: normalizedName, tasksURL: tasksURL)
        }
        emitBanner("Created project \(normalizedName)")
        return normalizedName
    }

    func renameProject(from sourceName: String, to destinationName: String) async throws -> Bool {
        guard let source = ProjectNameValidator.canonicalProject(named: sourceName, in: projectTitles) else {
            throw ProjectMutationError.projectNotFound(sourceName)
        }
        let destination = try ProjectNameValidator.normalizedName(destinationName)
        if ProjectNameValidator.canonicalProject(named: destination, in: projectTitles) != nil {
            throw ProjectMutationError.projectAlreadyExists(destination)
        }
        guard try await worker.renameProjectFiles(from: source, to: destination) == .success else {
            emitBanner(ProjectMutationError.conflict.localizedDescription)
            return false
        }
        ProjectAccentCatalog.shared.renameProject(from: source, to: destination)
        reloadVaultContents()
        emitBanner("Renamed \(source) to \(destination)")
        return true
    }

    func deleteProject(named sourceName: String, reassigningTasksTo destinationName: String) async throws -> Bool {
        guard let source = ProjectNameValidator.canonicalProject(named: sourceName, in: projectTitles) else {
            throw ProjectMutationError.projectNotFound(sourceName)
        }
        let destination: String
        if destinationName.normalizedWhitespace().caseInsensitiveCompare("General") == .orderedSame {
            destination = "General"
        } else if let canonical = ProjectNameValidator.canonicalProject(named: destinationName, in: projectTitles) {
            destination = canonical
        } else {
            throw ProjectMutationError.projectNotFound(destinationName)
        }
        guard source.caseInsensitiveCompare(destination) != .orderedSame else {
            throw ProjectMutationError.sameProject
        }
        guard try await worker.deleteProjectFiles(named: source, reassigningTasksTo: destination) == .success else {
            emitBanner(ProjectMutationError.conflict.localizedDescription)
            return false
        }
        ProjectAccentCatalog.shared.removeProject(source)
        reloadVaultContents()
        emitBanner("Deleted \(source); moved its tasks to \(destination)")
        return true
    }

    func defaultStagingVisibleDates() -> [String] {
        projectionBuilder.defaultStagingVisibleDates()
    }

    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int) {
        taskMutationService.reorderTasks(in: group, fromOffsets: fromOffsets, toOffset: toOffset)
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
        loadAvailabilitySettings(from: rootURL)
    }

    func clearLinkedVault() {
        filePresenterManager.stopPresenting()
        rootFolderURL = nil
        generalTasksURL = nil
        projectRoutes = []
        appWrittenLedgerVersions = [:]
        nextAppWriteGeneration = 0
        pendingPresenterRefreshTasks.values.forEach { $0.cancel() }
        pendingPresenterRefreshTasks = [:]
        applyOptimisticTasks([])
        isInitialized = false
        availabilityModel = .default
    }

    func applyVaultSnapshot(tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        self.generalTasksURL = generalTasksURL
        projectRoutes = routes
        applyProjection(projectionBuilder.build(from: tasks, knownProjectTitles: projectTitles))
        AppWidgetSnapshotCoordinator.shared.refresh(state: self)
        isInitialized = true
        presentLoadedLedgers()
    }

    private func loadAvailabilitySettings(from rootURL: URL) {
        do {
            availabilityModel = try VaultAvailabilitySettingsStore.load(from: rootURL)
        } catch {
            availabilityModel = .default
            emitBanner("Could not read availability settings; using defaults")
        }
    }

    func applyOptimisticTasks(_ tasks: [TaskItem]) {
        applyProjection(projectionBuilder.build(from: tasks, knownProjectTitles: projectTitles))
    }

    func ensureSessionProjectRoute(title: String, tasksURL: URL) {
        guard projectRoutes.contains(where: {
            $0.title.caseInsensitiveCompare(title) == .orderedSame
        }) == false else { return }
        let noteURL = tasksURL.deletingLastPathComponent().appendingPathComponent("\(title).md")
        projectRoutes.append(
            ProjectVaultRoute(
                title: title,
                noteURL: FileManager.default.fileExists(atPath: noteURL.path) ? noteURL : nil,
                tasksURL: tasksURL.standardizedFileURL
            )
        )
        projectRoutes.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        presentLoadedLedgers()
        applyProjection(projectionBuilder.build(from: Array(tasksByID.values), knownProjectTitles: projectTitles))
    }

    func reconcilePersistedAppWrites(at urls: Set<URL>) async throws {
        for url in urls.map(\.standardizedFileURL).sorted(by: { $0.path < $1.path }) {
            let contents = try await worker.readContents(of: url)
            let modificationDate = try await worker.fileModificationDate(for: url)
            nextAppWriteGeneration += 1
            appWrittenLedgerVersions[url] = (
                generation: nextAppWriteGeneration,
                contentHash: contents.sha256Digest
            )

            guard let descriptor = ledgerDescriptor(for: url) else { continue }
            let parsedTasks = contents.components(separatedBy: .newlines).enumerated().compactMap { index, line in
                parser.parseTaskLine(
                    rawLine: line,
                    fileURL: descriptor.url,
                    lineNumber: index,
                    fileModificationDate: modificationDate,
                    projectTitle: descriptor.projectTitle,
                    isGeneralTask: descriptor.isGeneralTask
                )
            }
            reconcilePersistedLedger(parsedTasks, at: descriptor.url)
        }
        vaultAvailabilityState = .available
    }

    func handleVaultFilePresentationEvent(_ event: VaultFilePresentationEvent) {
        switch event {
        case .changed(let url): scheduleExternalLedgerRefresh(at: url)
        case .moved(let oldURL, let newURL): applyExternalLedgerMove(from: oldURL, to: newURL)
        case .deleted(let url): confirmExternalLedgerDeletion(at: url)
        }
    }

    private func scheduleExternalLedgerRefresh(at url: URL) {
        let standardizedURL = url.standardizedFileURL
        pendingPresenterRefreshTasks[standardizedURL]?.cancel()
        pendingPresenterRefreshTasks[standardizedURL] = Task { @MainActor in
            // Coalesce the callback burst produced by an atomic replace. The eventual
            // decision is still content-hash based, not delay based.
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            self.pendingPresenterRefreshTasks[standardizedURL] = nil
            self.refreshExternallyChangedLedger(at: standardizedURL)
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
                let contentHash = contents.sha256Digest
                if self.appWrittenLedgerVersions[descriptor.url.standardizedFileURL]?.contentHash == contentHash {
                    self.vaultAvailabilityState = .available
                    return
                }
                let modificationDate = try await self.worker.fileModificationDate(for: descriptor.url)
                guard self.ledgerDescriptor(for: descriptor.url) != nil else { return }
                let parsedTasks = contents.components(separatedBy: .newlines).enumerated().compactMap { index, line in
                    self.parser.parseTaskLine(rawLine: line, fileURL: descriptor.url, lineNumber: index, fileModificationDate: modificationDate, projectTitle: descriptor.projectTitle, isGeneralTask: descriptor.isGeneralTask)
                }
                self.appWrittenLedgerVersions[descriptor.url.standardizedFileURL] = nil
                self.applyExternalLedgerTasks(parsedTasks, replacing: descriptor.url)
                self.vaultAvailabilityState = .available
            } catch {
                self.emitBanner("Unable to refresh externally changed file: \(descriptor.url.lastPathComponent)")
            }
        }
    }

    private func reconcilePersistedLedger(_ parsedTasks: [TaskItem], at fileURL: URL) {
        let standardizedURL = fileURL.standardizedFileURL
        let currentFileTasks = currentTasks.filter {
            $0.sourceFileURL.standardizedFileURL == standardizedURL
        }
        let existingByIdentity = currentFileTasks.reduce(into: [String: TaskItem]()) { result, task in
            let identity = persistenceIdentity(for: task)
            if result[identity] == nil {
                result[identity] = task
            }
        }
        let positionalTasks = currentFileTasks.sorted { $0.sourceLineNumber < $1.sourceLineNumber }
        let canReconcilePositionally = positionalTasks.count == parsedTasks.count
        let reconciledTasks = parsedTasks.enumerated().map { index, persistedTask in
            if let existingTask = existingByIdentity[persistenceIdentity(for: persistedTask)] {
                return existingTask.replacingPersistenceMetadata(with: persistedTask)
            }
            if canReconcilePositionally {
                return positionalTasks[index].replacingPersistenceMetadata(with: persistedTask)
            }
            return persistedTask
        }
        applyOptimisticTasks(
            currentTasks.filter { $0.sourceFileURL.standardizedFileURL != standardizedURL }
                + TaskHierarchyBuilder.link(reconciledTasks)
        )
    }

    private func confirmExternalLedgerDeletion(at url: URL) {
        let standardizedURL = url.standardizedFileURL
        guard ledgerDescriptor(for: standardizedURL) != nil else { return }
        Task(priority: .background) { @MainActor in
            // A coordinated atomic replacement can briefly remove the old inode.
            // Once it settles, content identity determines whether this was an echo.
            try? await Task.sleep(nanoseconds: 150_000_000)
            do {
                _ = try await self.worker.readContents(of: standardizedURL)
                self.scheduleExternalLedgerRefresh(at: standardizedURL)
            } catch let error as VaultFileAvailabilityError {
                switch error {
                case .downloadTimedOut:
                    self.vaultAvailabilityState = .downloading(fileName: standardizedURL.lastPathComponent)
                case .unavailable:
                    self.vaultAvailabilityState = .unavailable(fileName: standardizedURL.lastPathComponent)
                }
            } catch let error as CocoaError
                where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                guard self.ledgerDescriptor(for: standardizedURL) != nil else { return }
                self.applyExternalLedgerDeletion(at: standardizedURL)
            } catch {
                self.emitBanner("Unable to verify externally changed file: \(standardizedURL.lastPathComponent)")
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
        applyOptimisticTasks(
            existingTasks.filter { $0.sourceFileURL.standardizedFileURL != fileURL.standardizedFileURL }
                + TaskHierarchyBuilder.link(reconciledTasks)
        )
    }

    private func applyExternalLedgerMove(from oldURL: URL, to newURL: URL) {
        guard let descriptor = ledgerDescriptor(for: oldURL) else { return }
        let oldURL = oldURL.standardizedFileURL
        let newURL = newURL.standardizedFileURL
        appWrittenLedgerVersions[oldURL] = nil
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
        appWrittenLedgerVersions[standardizedURL] = nil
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

    private func persistenceIdentity(for task: TaskItem) -> String {
        task.stableID ?? task.sourceLineHash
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
        liveActivityController.synchronize(tasks: projection.tasksByID.map(\.value))
    }

    func flush() {
        worker.flush()
    }

    func autoPlanWeek() {
        Task { @MainActor in
            let targetDates = defaultStagingVisibleDates()
            var schedule = scheduledBlocksByDate
            for (date, blocks) in await externalCalendarBlocks(for: targetDates) {
                schedule[date, default: []].append(contentsOf: blocks)
            }
            let requests = SchedulingConstraintSolver.proposeWeekPlan(
                stagingTasks: stagingBacklogTasks,
                targetDates: targetDates,
                existingSchedule: schedule,
                availability: availabilityModel
            )
            guard !requests.isEmpty else {
                emitBanner("No unassigned staging tasks fit into current free slots")
                return
            }
            do {
                switch try await applySchedulingBatchAndWait(requests) {
                case .success:
                    emitBanner("Applied \(requests.count) planned placement(s)")
                case .writeConflict:
                    emitBanner("Week plan changed outside Next — nothing was written")
                case let .schedulingConflict(message):
                    emitBanner(message)
                }
            } catch {
                emitBanner("Unable to apply week plan — nothing was written")
            }
        }
    }

    func consumeWeekPlanPreviewRequest() -> Bool {
        guard isWeekPlanPreviewRequested else { return false }
        isWeekPlanPreviewRequested = false
        return true
    }

    @objc private func handleBatchScheduleRequested() {
        isWeekPlanPreviewRequested = true
    }

    #if os(macOS)
    @objc private func handleLifecycleFlush() {
        flush()
    }
    #endif
}
