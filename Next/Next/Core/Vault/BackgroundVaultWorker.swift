import Foundation

actor BackgroundVaultWorker: VaultWorkering {
    private let fileManager: any FileManaging
    private let parser: any MarkdownTaskParsing
    private let writer: any ConflictSafeWriting
    private let coordinationQueue: DispatchQueue
    private let bookmarkResolver: any BookmarkResolving
    private let securityScopeManager: any SecurityScopeManaging
    private let fileCoordinator: any FileCoordinating
    private let dateProvider: any DateProviding
    private let calendarProvider: any CalendarProviding

    init(
        parser: any MarkdownTaskParsing = MarkdownTaskParser(),
        writer: any ConflictSafeWriting = VaultWriter(),
        fileManager: any FileManaging = FileManager.default,
        bookmarkResolver: any BookmarkResolving = UserDefaultsBookmarkResolver(),
        securityScopeManager: any SecurityScopeManaging = SystemSecurityScopeManager(),
        fileCoordinator: any FileCoordinating = SystemFileCoordinator(),
        dateProvider: any DateProviding = SystemDateProvider(),
        calendarProvider: any CalendarProviding = SystemCalendarProvider()
    ) {
        self.parser = parser
        self.writer = writer
        self.fileManager = fileManager
        self.bookmarkResolver = bookmarkResolver
        self.securityScopeManager = securityScopeManager
        self.fileCoordinator = fileCoordinator
        self.dateProvider = dateProvider
        self.calendarProvider = calendarProvider
        self.coordinationQueue = DispatchQueue(
            label: "com.architecture.vault.coordination",
            qos: .userInitiated
        )
    }

    private func executeCoordinatedRead<T: Sendable>(for url: URL, block: @escaping (URL) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            coordinationQueue.async {
                do {
                    let rootURL = try self.bookmarkResolver.resolvedVaultURL()
                    guard self.securityScopeManager.startAccessing(rootURL) else {
                        continuation.resume(throwing: VaultBookmarkError.securityScopeDenied)
                        return
                    }
                    defer {
                        self.securityScopeManager.stopAccessing(rootURL)
                    }

                    let value = try self.fileCoordinator.coordinateRead(at: url, block: block)
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func executeCoordinatedWrite<T: Sendable>(for url: URL, block: @escaping (URL) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            coordinationQueue.async {
                do {
                    let rootURL = try self.bookmarkResolver.resolvedVaultURL()
                    guard self.securityScopeManager.startAccessing(rootURL) else {
                        continuation.resume(throwing: VaultBookmarkError.securityScopeDenied)
                        return
                    }
                    defer {
                        self.securityScopeManager.stopAccessing(rootURL)
                    }

                    let value = try self.fileCoordinator.coordinateWrite(at: url, block: block)
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func loadSnapshotAndParse(rootURL: URL) async throws -> (tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        try await loadSnapshotAndParse(rootURL: rootURL, applyingSanitization: true)
    }

    func writeMutation(mutation: ConflictSafeLineMutation) async throws -> ConflictSafeWriteResult {
        let writer = self.writer
        return try await executeCoordinatedWrite(for: mutation.fileURL) { coordinatedURL in
            let coordinatedMutation = ConflictSafeLineMutation(
                fileURL: coordinatedURL,
                lineNumber: mutation.lineNumber,
                expectedLineHash: mutation.expectedLineHash,
                expectedModificationDate: mutation.expectedModificationDate,
                updatedLine: mutation.updatedLine
            )
            return try writer.replaceLine(coordinatedMutation)
        }
    }

    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) async throws -> ConflictSafeWriteResult {
        let writer = self.writer
        return try await executeCoordinatedWrite(for: fileURL) { coordinatedURL in
            return try writer.appendLine(line, to: coordinatedURL, expectedModificationDate: expectedModificationDate)
        }
    }

    func deleteLine(deletion: ConflictSafeLineDeletion) async throws -> ConflictSafeWriteResult {
        let writer = self.writer
        return try await executeCoordinatedWrite(for: deletion.fileURL) { coordinatedURL in
            let coordinatedDeletion = ConflictSafeLineDeletion(
                fileURL: coordinatedURL,
                lineNumber: deletion.lineNumber,
                expectedLineHash: deletion.expectedLineHash,
                expectedModificationDate: deletion.expectedModificationDate
            )
            return try writer.deleteLine(coordinatedDeletion)
        }
    }

    func fileModificationDate(for fileURL: URL) async throws -> Date? {
        let fileManager = self.fileManager
        return try await executeCoordinatedRead(for: fileURL) { coordinatedURL in
            let attributes = try fileManager.attributesOfItem(atPath: coordinatedURL.path)
            return attributes[.modificationDate] as? Date
        }
    }

    func readContents(of fileURL: URL) async throws -> String {
        try await executeCoordinatedRead(for: fileURL) { coordinatedURL in
            try self.fileManager.stringContents(of: coordinatedURL)
        }
    }

    func readFrontmatterPalette(for noteURL: URL) async throws -> ProjectPalette {
        try await executeCoordinatedRead(for: noteURL) { coordinatedURL in
            ProjectFrontmatterParser().palette(at: coordinatedURL)
        }
    }

    func ensureVaultStructure(at rootURL: URL) async throws {
        let fileManager = self.fileManager
        try await executeCoordinatedWrite(for: rootURL) { coordinatedURL in
            let projectsDirectoryURL = coordinatedURL.appendingPathComponent("01_Projects", isDirectory: true)
            let generalTasksURL = coordinatedURL.appendingPathComponent("General.tasks.md")

            if !fileManager.fileExists(atPath: projectsDirectoryURL.path) {
                try fileManager.createDirectory(at: projectsDirectoryURL, withIntermediateDirectories: true)
            }

            try self.innerEnsureFileExists(at: generalTasksURL, fileManager: fileManager)
        }
    }

    func ensureFileExists(at fileURL: URL) async throws {
        let fileManager = self.fileManager
        try await executeCoordinatedWrite(for: fileURL) { coordinatedURL in
            try self.innerEnsureFileExists(at: coordinatedURL, fileManager: fileManager)
        }
    }

    private nonisolated func innerEnsureFileExists(at fileURL: URL, fileManager: any FileManaging) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        if !fileManager.fileExists(atPath: fileURL.path) {
            try fileManager.writeString("", to: fileURL, atomically: true)
        }
    }

    private func loadSnapshotAndParse(
        rootURL: URL,
        applyingSanitization: Bool
    ) async throws -> (tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        let snapshot = try await buildSnapshot(rootURL: rootURL)

        let generalTasks = try await parseTasks(
            in: snapshot.generalTasksURL,
            projectTitle: "General",
            isGeneralTask: true,
            applyingSanitization: applyingSanitization
        )

        var allTasks = generalTasks.tasks
        var pendingReplacements = generalTasks.pendingReplacements
        var pendingTransfers: Set<PendingCheckboxTransfer> = []

        for route in snapshot.projectRoutes {
            if let tasksURL = route.tasksURL {
                let parsedTasks = try await parseTasks(
                    in: tasksURL,
                    projectTitle: route.title,
                    isGeneralTask: false,
                    applyingSanitization: applyingSanitization
                )
                allTasks.append(contentsOf: parsedTasks.tasks)
                pendingReplacements.append(contentsOf: parsedTasks.pendingReplacements)
            }

            if applyingSanitization, let noteURL = route.noteURL {
                let transfers = try await parseNoteTransfers(in: noteURL)
                pendingTransfers.formUnion(transfers)
            }
        }

        if applyingSanitization, !pendingReplacements.isEmpty || !pendingTransfers.isEmpty {
            try await applySanitization(
                replacements: pendingReplacements,
                transfers: Array(pendingTransfers),
                generalTasksURL: snapshot.generalTasksURL
            )
            return try await loadSnapshotAndParse(rootURL: rootURL, applyingSanitization: false)
        }

        if try await applyRolloverSweepIfNeeded(tasks: allTasks) {
            return try await loadSnapshotAndParse(rootURL: rootURL, applyingSanitization: false)
        }

        return (
            tasks: allTasks,
            routes: snapshot.projectRoutes,
            generalTasksURL: snapshot.generalTasksURL
        )
    }

    private func parseTasks(
        in fileURL: URL,
        projectTitle: String,
        isGeneralTask: Bool,
        applyingSanitization: Bool
    ) async throws -> (tasks: [TaskItem], pendingReplacements: [ConflictSafeLineMutation]) {
        let fileManager = self.fileManager
        let parser = self.parser
        return try await executeCoordinatedRead(for: fileURL) { coordinatedURL in
            let fileAttributes = try fileManager.attributesOfItem(atPath: coordinatedURL.path)
            let fileSize = fileAttributes[.size] as? Int64 ?? 0
            guard fileSize < 104_857_600 else {
                throw CocoaError(.fileReadTooLarge)
            }

            let fileContents = try fileManager.stringContents(of: coordinatedURL)
            let modificationDate = fileAttributes[.modificationDate] as? Date
            let lines = fileContents.components(separatedBy: "\n")

            var tasks: [TaskItem] = []
            var pendingReplacements: [ConflictSafeLineMutation] = []

            for (index, rawLine) in lines.enumerated() {
                if
                    applyingSanitization,
                    let sanitizedLine = parser.sanitizedCheckboxLine(from: rawLine),
                    sanitizedLine != rawLine.normalizedTaskLine
                {
                    pendingReplacements.append(
                        ConflictSafeLineMutation(
                            fileURL: fileURL,
                            lineNumber: index,
                            expectedLineHash: rawLine.sha256Digest,
                            expectedModificationDate: modificationDate,
                            updatedLine: sanitizedLine
                        )
                    )
                }

                if let task = parser.parseTaskLine(
                    rawLine: rawLine,
                    fileURL: fileURL,
                    lineNumber: index,
                    fileModificationDate: modificationDate,
                    projectTitle: projectTitle,
                    isGeneralTask: isGeneralTask
                ) {
                    tasks.append(task)
                }
            }

            return (tasks, pendingReplacements)
        }
    }

    private func parseNoteTransfers(in noteURL: URL) async throws -> Set<PendingCheckboxTransfer> {
        let fileManager = self.fileManager
        let parser = self.parser
        return try await executeCoordinatedRead(for: noteURL) { coordinatedURL in
            let fileAttributes = try fileManager.attributesOfItem(atPath: coordinatedURL.path)
            let fileSize = fileAttributes[.size] as? Int64 ?? 0
            guard fileSize < 104_857_600 else {
                throw CocoaError(.fileReadTooLarge)
            }

            let noteContents = try fileManager.stringContents(of: coordinatedURL)
            let lines = noteContents.components(separatedBy: "\n")

            return Set(lines.compactMap { rawLine in
                guard let sanitizedLine = parser.generalTransferLine(from: rawLine) else { return nil }
                return PendingCheckboxTransfer(originalLine: rawLine, sanitizedLine: sanitizedLine)
            })
        }
    }

    private func applySanitization(
        replacements: [ConflictSafeLineMutation],
        transfers: [PendingCheckboxTransfer],
        generalTasksURL: URL
    ) async throws {
        for mutation in replacements {
            _ = try await writeMutation(mutation: mutation)
        }

        for transfer in transfers {
            _ = try await appendLine(transfer.sanitizedLine, to: generalTasksURL, expectedModificationDate: nil)
        }
    }

    private func applyRolloverSweepIfNeeded(tasks: [TaskItem]) async throws -> Bool {
        let coordinator = RolloverCoordinator(
            parser: parser,
            dateProvider: dateProvider,
            calendarProvider: calendarProvider
        )
        return try await coordinator.applySweep(tasks: tasks) { mutation in
            try await self.writeMutation(mutation: mutation)
        }
    }

    private func buildSnapshot(rootURL: URL) async throws -> VaultSnapshot {
        let fileManager = self.fileManager
        return try await executeCoordinatedRead(for: rootURL) { coordinatedURL in
            let generalTasksURL = coordinatedURL.appendingPathComponent("General.tasks.md")
            let projectsDirectoryURL = coordinatedURL.appendingPathComponent("01_Projects", isDirectory: true)
            let fileURLs = try fileManager.contentsOfDirectory(
                at: projectsDirectoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )

            var routesByTitle: [String: ProjectVaultRoute] = [:]

            for fileURL in fileURLs where fileURL.pathExtension == "md" {
                if fileURL.lastPathComponent.hasSuffix(".tasks.md") {
                    let title = fileURL.deletingPathExtension().deletingPathExtension().lastPathComponent
                    let existingRoute = routesByTitle[title]
                    routesByTitle[title] = ProjectVaultRoute(
                        title: title,
                        noteURL: existingRoute?.noteURL,
                        tasksURL: fileURL
                    )
                } else {
                    let title = fileURL.deletingPathExtension().lastPathComponent
                    let existingRoute = routesByTitle[title]
                    routesByTitle[title] = ProjectVaultRoute(
                        title: title,
                        noteURL: fileURL,
                        tasksURL: existingRoute?.tasksURL
                    )
                }
            }

            return VaultSnapshot(
                rootURL: coordinatedURL,
                generalTasksURL: generalTasksURL,
                projectRoutes: routesByTitle.values.sorted { $0.title < $1.title }
            )
        }
    }

    func overwriteFile(at fileURL: URL, with contents: String) async throws {
        let fileManager = self.fileManager
        try await executeCoordinatedWrite(for: fileURL) { coordinatedURL in
            try fileManager.writeString(contents, to: coordinatedURL, atomically: true)
        }
    }

    nonisolated func flush() {
        coordinationQueue.sync {}
    }
}
