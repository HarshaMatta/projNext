import Foundation

nonisolated struct TaskLedgerBatchRollbackError: LocalizedError {
    let writeError: Error
    let rollbackError: Error

    var errorDescription: String? {
        "Task injection failed and rollback was incomplete: \(rollbackError.localizedDescription)"
    }
}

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
    private let ubiquitousItemManager: any UbiquitousItemManaging
    private let ubiquitousDownloadTimeout: TimeInterval

    init(
        parser: any MarkdownTaskParsing = MarkdownTaskParser(),
        writer: any ConflictSafeWriting = VaultWriter(),
        fileManager: any FileManaging = FileManager.default,
        bookmarkResolver: any BookmarkResolving = UserDefaultsBookmarkResolver(),
        securityScopeManager: any SecurityScopeManaging = SystemSecurityScopeManager(),
        fileCoordinator: any FileCoordinating = SystemFileCoordinator(),
        dateProvider: any DateProviding = SystemDateProvider(),
        calendarProvider: any CalendarProviding = SystemCalendarProvider(),
        ubiquitousItemManager: any UbiquitousItemManaging = SystemUbiquitousItemManager(),
        ubiquitousDownloadTimeout: TimeInterval = 30
    ) {
        self.parser = parser
        self.writer = writer
        self.fileManager = fileManager
        self.bookmarkResolver = bookmarkResolver
        self.securityScopeManager = securityScopeManager
        self.fileCoordinator = fileCoordinator
        self.dateProvider = dateProvider
        self.calendarProvider = calendarProvider
        self.ubiquitousItemManager = ubiquitousItemManager
        self.ubiquitousDownloadTimeout = ubiquitousDownloadTimeout
        self.coordinationQueue = DispatchQueue(
            label: "com.architecture.vault.coordination",
            qos: .userInitiated
        )
    }

    private func executeCoordinatedRead<T: Sendable>(for url: URL, block: @escaping (URL) throws -> T) async throws -> T {
        let ubiquitousItemManager = self.ubiquitousItemManager
        let ubiquitousDownloadTimeout = self.ubiquitousDownloadTimeout
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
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

                    try Self.ensureUbiquitousItemIsAvailable(
                        at: url,
                        manager: ubiquitousItemManager,
                        timeout: ubiquitousDownloadTimeout
                    )
                    let value = try self.fileCoordinator.coordinateRead(at: url, block: block)
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func ensureUbiquitousItemIsAvailable(
        at url: URL,
        manager: any UbiquitousItemManaging,
        timeout: TimeInterval
    ) throws {
        switch try manager.status(for: url) {
        case .notUbiquitous, .current:
            return
        case .unavailable:
            throw VaultFileAvailabilityError.unavailable(url)
        case .notDownloaded:
            do {
                try manager.startDownloading(at: url)
            } catch {
                throw VaultFileAvailabilityError.unavailable(url)
            }
        case .downloading:
            break
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            switch try manager.status(for: url) {
            case .notUbiquitous, .current:
                return
            case .unavailable:
                throw VaultFileAvailabilityError.unavailable(url)
            case .notDownloaded:
                do {
                    try manager.startDownloading(at: url)
                } catch {
                    throw VaultFileAvailabilityError.unavailable(url)
                }
            case .downloading:
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw VaultFileAvailabilityError.downloadTimedOut(url)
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
        try await recoverIncompleteTransactions(at: rootURL)
        return try await loadSnapshotAndParse(rootURL: rootURL, applyingSanitization: true)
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

    func writeMutationsAtomically(_ mutations: [ConflictSafeLineMutation]) async throws -> ConflictSafeWriteResult {
        guard !mutations.isEmpty else { return .success }
        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let writer = self.writer
        return try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            try writer.replaceLinesAtomically(mutations, inVault: coordinatedRootURL)
        }
    }

    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion]
    ) async throws -> ConflictSafeWriteResult {
        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let writer = self.writer
        return try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            try writer.applyTaskTransaction(
                mutations: mutations,
                appends: appends,
                deletions: deletions,
                inVault: coordinatedRootURL
            )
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
            try VaultTransactionJournalStore.recover(in: coordinatedURL)
            let projectsDirectoryURL = coordinatedURL.appendingPathComponent("01_Projects", isDirectory: true)
            let generalTasksURL = coordinatedURL.appendingPathComponent("General.tasks.md")

            if !fileManager.fileExists(atPath: projectsDirectoryURL.path) {
                try fileManager.createDirectory(at: projectsDirectoryURL, withIntermediateDirectories: true)
            }

            try self.innerEnsureFileExists(at: generalTasksURL, fileManager: fileManager)
        }
    }

    private func recoverIncompleteTransactions(at rootURL: URL) async throws {
        try await executeCoordinatedWrite(for: rootURL) { coordinatedURL in
            try VaultTransactionJournalStore.recover(in: coordinatedURL)
        }
    }

    func ensureFileExists(at fileURL: URL) async throws {
        let fileManager = self.fileManager
        try await executeCoordinatedWrite(for: fileURL) { coordinatedURL in
            try self.innerEnsureFileExists(at: coordinatedURL, fileManager: fileManager)
        }
    }

    func createProjectFiles(named name: String) async throws {
        let name = try ProjectNameValidator.normalizedName(name)
        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let fileManager = self.fileManager
        let frontmatter = Self.defaultProjectFrontmatter(named: name)

        try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            let projectsURL = coordinatedRootURL.appendingPathComponent("01_Projects", isDirectory: true)
            let noteURL = projectsURL.appendingPathComponent("\(name).md")
            let tasksURL = projectsURL.appendingPathComponent("\(name).tasks.md")

            if !fileManager.fileExists(atPath: projectsURL.path) {
                try fileManager.createDirectory(at: projectsURL, withIntermediateDirectories: true)
            }
            if !fileManager.fileExists(atPath: noteURL.path) {
                try fileManager.writeString(frontmatter, to: noteURL, atomically: true)
            }
            if !fileManager.fileExists(atPath: tasksURL.path) {
                try fileManager.writeString("", to: tasksURL, atomically: true)
            }
        }
    }

    func renameProjectFiles(
        from sourceName: String,
        to destinationName: String
    ) async throws -> ConflictSafeWriteResult {
        let sourceName = try ProjectNameValidator.normalizedName(sourceName)
        let destinationName = try ProjectNameValidator.normalizedName(destinationName)
        guard sourceName.caseInsensitiveCompare(destinationName) != .orderedSame else {
            throw ProjectMutationError.sameProject
        }
        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let fileManager = self.fileManager
        let parser = self.parser

        return try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            let projectsURL = coordinatedRootURL.appendingPathComponent("01_Projects", isDirectory: true)
            let sourceNoteURL = projectsURL.appendingPathComponent("\(sourceName).md")
            let sourceTasksURL = projectsURL.appendingPathComponent("\(sourceName).tasks.md")
            let destinationNoteURL = projectsURL.appendingPathComponent("\(destinationName).md")
            let destinationTasksURL = projectsURL.appendingPathComponent("\(destinationName).tasks.md")

            let sourceNoteExists = fileManager.fileExists(atPath: sourceNoteURL.path)
            let sourceTasksExists = fileManager.fileExists(atPath: sourceTasksURL.path)
            guard sourceNoteExists || sourceTasksExists else {
                throw ProjectMutationError.projectNotFound(sourceName)
            }
            guard !fileManager.fileExists(atPath: destinationNoteURL.path),
                  !fileManager.fileExists(atPath: destinationTasksURL.path) else {
                throw ProjectMutationError.projectAlreadyExists(destinationName)
            }

            let originalNote = sourceNoteExists
                ? try fileManager.stringContents(of: sourceNoteURL)
                : Self.defaultProjectFrontmatter(named: sourceName)
            let originalTasks = sourceTasksExists
                ? try fileManager.stringContents(of: sourceTasksURL)
                : ""
            try Self.validateTaskLedger(
                originalTasks,
                projectTitle: sourceName,
                fileURL: sourceTasksURL,
                parser: parser
            )
            let renamedNote = ProjectFrontmatterParser().mutating(
                contents: originalNote,
                updates: ["title": "\"\(destinationName)\""]
            )

            do {
                try fileManager.writeString(renamedNote, to: destinationNoteURL, atomically: true)
                guard try fileManager.stringContents(of: destinationNoteURL) == renamedNote else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try fileManager.writeString(originalTasks, to: destinationTasksURL, atomically: true)
                guard try fileManager.stringContents(of: destinationTasksURL) == originalTasks else {
                    throw CocoaError(.fileWriteUnknown)
                }
                if sourceNoteExists { try fileManager.removeItem(at: sourceNoteURL) }
                if sourceTasksExists { try fileManager.removeItem(at: sourceTasksURL) }
                return .success
            } catch {
                try? fileManager.removeItem(at: destinationNoteURL)
                try? fileManager.removeItem(at: destinationTasksURL)
                if sourceNoteExists, !fileManager.fileExists(atPath: sourceNoteURL.path) {
                    try? fileManager.writeString(originalNote, to: sourceNoteURL, atomically: true)
                }
                if sourceTasksExists, !fileManager.fileExists(atPath: sourceTasksURL.path) {
                    try? fileManager.writeString(originalTasks, to: sourceTasksURL, atomically: true)
                }
                throw error
            }
        }
    }

    func deleteProjectFiles(
        named sourceName: String,
        reassigningTasksTo destinationName: String
    ) async throws -> ConflictSafeWriteResult {
        let sourceName = try ProjectNameValidator.normalizedName(sourceName)
        let normalizedDestination = destinationName.normalizedWhitespace()
        let destinationName = normalizedDestination.caseInsensitiveCompare("General") == .orderedSame
            ? "General"
            : try ProjectNameValidator.normalizedName(normalizedDestination)
        guard sourceName.caseInsensitiveCompare(destinationName) != .orderedSame else {
            throw ProjectMutationError.sameProject
        }

        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let fileManager = self.fileManager
        let parser = self.parser
        return try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            let projectsURL = coordinatedRootURL.appendingPathComponent("01_Projects", isDirectory: true)
            let sourceNoteURL = projectsURL.appendingPathComponent("\(sourceName).md")
            let sourceTasksURL = projectsURL.appendingPathComponent("\(sourceName).tasks.md")
            let destinationTasksURL = destinationName == "General"
                ? coordinatedRootURL.appendingPathComponent("General.tasks.md")
                : projectsURL.appendingPathComponent("\(destinationName).tasks.md")

            let sourceNoteExists = fileManager.fileExists(atPath: sourceNoteURL.path)
            let sourceTasksExists = fileManager.fileExists(atPath: sourceTasksURL.path)
            guard sourceNoteExists || sourceTasksExists else {
                throw ProjectMutationError.projectNotFound(sourceName)
            }
            guard fileManager.fileExists(atPath: destinationTasksURL.path) else {
                throw ProjectMutationError.projectNotFound(destinationName)
            }

            let originalNote = sourceNoteExists ? try fileManager.stringContents(of: sourceNoteURL) : nil
            let originalSourceTasks = sourceTasksExists ? try fileManager.stringContents(of: sourceTasksURL) : ""
            let originalDestinationTasks = try fileManager.stringContents(of: destinationTasksURL)
            let sourceIDs = try Self.validateTaskLedger(
                originalSourceTasks,
                projectTitle: sourceName,
                fileURL: sourceTasksURL,
                parser: parser
            )
            let destinationIDs = try Self.validateTaskLedger(
                originalDestinationTasks,
                projectTitle: destinationName,
                fileURL: destinationTasksURL,
                parser: parser
            )
            if let duplicateID = sourceIDs.intersection(destinationIDs).first {
                throw ProjectMutationError.conflictingTaskIdentity(duplicateID)
            }

            let sourcePayload = originalSourceTasks.trimmingCharacters(in: .newlines)
            let updatedDestinationTasks: String
            if sourcePayload.isEmpty {
                updatedDestinationTasks = originalDestinationTasks
            } else {
                let separator = originalDestinationTasks.isEmpty || originalDestinationTasks.hasSuffix("\n") ? "" : "\n"
                updatedDestinationTasks = originalDestinationTasks + separator + sourcePayload + "\n"
            }

            do {
                if updatedDestinationTasks != originalDestinationTasks {
                    try fileManager.writeString(updatedDestinationTasks, to: destinationTasksURL, atomically: true)
                    guard try fileManager.stringContents(of: destinationTasksURL) == updatedDestinationTasks else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
                if sourceTasksExists { try fileManager.removeItem(at: sourceTasksURL) }
                if sourceNoteExists { try fileManager.removeItem(at: sourceNoteURL) }
                return .success
            } catch {
                if let currentDestination = try? fileManager.stringContents(of: destinationTasksURL),
                   currentDestination == updatedDestinationTasks {
                    try? fileManager.writeString(originalDestinationTasks, to: destinationTasksURL, atomically: true)
                }
                if sourceTasksExists, !fileManager.fileExists(atPath: sourceTasksURL.path) {
                    try? fileManager.writeString(originalSourceTasks, to: sourceTasksURL, atomically: true)
                }
                if let originalNote, !fileManager.fileExists(atPath: sourceNoteURL.path) {
                    try? fileManager.writeString(originalNote, to: sourceNoteURL, atomically: true)
                }
                throw error
            }
        }
    }

    func appendTaskLinesAtomically(_ appends: [TaskLedgerBatchAppend]) async throws {
        guard !appends.isEmpty else { return }

        let rootURL = try bookmarkResolver.resolvedVaultURL()
        let fileManager = self.fileManager

        try await executeCoordinatedWrite(for: rootURL) { coordinatedRootURL in
            let standardizedRootURL = coordinatedRootURL.standardizedFileURL
            let rootPathPrefix = standardizedRootURL.path.hasSuffix("/")
                ? standardizedRootURL.path
                : standardizedRootURL.path + "/"
            var linesByURL: [URL: [String]] = [:]

            for append in appends {
                let targetURL = append.fileURL.standardizedFileURL
                guard targetURL.path.hasPrefix(rootPathPrefix) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                linesByURL[targetURL, default: []].append(contentsOf: append.lines)
            }

            struct StagedWrite {
                let fileURL: URL
                let existed: Bool
                let originalContents: String
                let updatedContents: String
            }

            var stagedWrites: [StagedWrite] = []
            for fileURL in linesByURL.keys.sorted(by: { $0.path < $1.path }) {
                let directoryURL = fileURL.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: directoryURL.path) {
                    try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                }

                let existed = fileManager.fileExists(atPath: fileURL.path)
                let originalContents = existed ? try fileManager.stringContents(of: fileURL) : ""
                var knownLines = Set(
                    originalContents
                        .components(separatedBy: .newlines)
                        .map { $0.taskLineWithoutStableID.lowercased() }
                )
                var newLines: [String] = []
                for line in linesByURL[fileURL] ?? [] {
                    let key = line.taskLineWithoutStableID.lowercased()
                    if knownLines.insert(key).inserted {
                        newLines.append(line)
                    }
                }
                guard !newLines.isEmpty else { continue }

                let separator = originalContents.isEmpty || originalContents.hasSuffix("\n") ? "" : "\n"
                let updatedContents = originalContents + separator + newLines.joined(separator: "\n") + "\n"
                stagedWrites.append(
                    StagedWrite(
                        fileURL: fileURL,
                        existed: existed,
                        originalContents: originalContents,
                        updatedContents: updatedContents
                    )
                )
            }

            var committedWrites: [StagedWrite] = []
            do {
                for stagedWrite in stagedWrites {
                    committedWrites.append(stagedWrite)
                    try fileManager.writeString(
                        stagedWrite.updatedContents,
                        to: stagedWrite.fileURL,
                        atomically: true
                    )
                    let verifiedContents = try fileManager.stringContents(of: stagedWrite.fileURL)
                    guard verifiedContents == stagedWrite.updatedContents else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            } catch {
                let writeError = error
                var firstRollbackError: Error?
                for committedWrite in committedWrites.reversed() {
                    do {
                        if committedWrite.existed {
                            try fileManager.writeString(
                                committedWrite.originalContents,
                                to: committedWrite.fileURL,
                                atomically: true
                            )
                            let restoredContents = try fileManager.stringContents(of: committedWrite.fileURL)
                            guard restoredContents == committedWrite.originalContents else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                        } else if fileManager.fileExists(atPath: committedWrite.fileURL.path) {
                            try fileManager.removeItem(at: committedWrite.fileURL)
                        }
                    } catch {
                        if firstRollbackError == nil {
                            firstRollbackError = error
                        }
                    }
                }

                if let firstRollbackError {
                    throw TaskLedgerBatchRollbackError(
                        writeError: writeError,
                        rollbackError: firstRollbackError
                    )
                }
                throw writeError
            }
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

    private nonisolated static func defaultProjectFrontmatter(named name: String) -> String {
        "---\ntitle: \"\(name)\"\ncolor: matcha\n---\n"
    }

    @discardableResult
    private nonisolated static func validateTaskLedger(
        _ contents: String,
        projectTitle: String,
        fileURL: URL,
        parser: any MarkdownTaskParsing
    ) throws -> Set<String> {
        var stableIDs = Set<String>()
        for (index, line) in contents.components(separatedBy: .newlines).enumerated() {
            guard !line.normalizedWhitespace().isEmpty else { continue }
            guard let task = parser.parseTaskLine(
                rawLine: line,
                fileURL: fileURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: projectTitle,
                isGeneralTask: projectTitle == "General"
            ) else {
                throw ProjectMutationError.malformedTaskLedger(projectTitle)
            }
            if let stableID = task.stableID {
                guard stableIDs.insert(stableID).inserted else {
                    throw ProjectMutationError.conflictingTaskIdentity(stableID)
                }
            }
        }
        return stableIDs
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
            var usedStableIDs = Set<String>()

            for (index, rawLine) in lines.enumerated() {
                let parsedTask = parser.parseTaskLine(
                    rawLine: rawLine,
                    fileURL: fileURL,
                    lineNumber: index,
                    fileModificationDate: modificationDate,
                    projectTitle: projectTitle,
                    isGeneralTask: isGeneralTask
                )
                let existingStableID = parser.stableID(from: rawLine)
                let sanitizationID: String
                if let existingStableID, !usedStableIDs.contains(existingStableID) {
                    sanitizationID = existingStableID
                } else {
                    var generatedID = UUID().uuidString
                    while usedStableIDs.contains(generatedID) {
                        generatedID = UUID().uuidString
                    }
                    sanitizationID = generatedID
                }
                if parsedTask != nil {
                    usedStableIDs.insert(sanitizationID)
                }

                if applyingSanitization,
                   parsedTask != nil,
                   let sanitizedLine = parser.sanitizedTaskLine(from: rawLine, stableID: sanitizationID),
                   sanitizedLine != rawLine.normalizedTaskLine {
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

                if let task = parsedTask {
                    tasks.append(task)
                }
            }

            return (TaskHierarchyBuilder.link(tasks), pendingReplacements)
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

    func overwriteFile(at fileURL: URL, with contents: String, expectedContents: String) async throws -> ConflictSafeWriteResult {
        let fileManager = self.fileManager
        return try await executeCoordinatedWrite(for: fileURL) { coordinatedURL in
            guard try fileManager.stringContents(of: coordinatedURL) == expectedContents else {
                return .conflict
            }
            try fileManager.writeString(contents, to: coordinatedURL, atomically: true)
            return .success
        }
    }

    nonisolated func flush() {
        coordinationQueue.sync {}
    }
}
