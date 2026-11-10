import Foundation

@available(*, deprecated, message: "Use TaskRepository for V2 mutations; Markdown write paths are decommissioned")
nonisolated final class VaultWriter: ConflictSafeWriting, @unchecked Sendable {
    private static let fileMutationLock = NSLock()
    private let fileManager: any FileManaging
    private let engine: MarkdownFileSystemEngine

    init(fileManager: any FileManaging = FileManager.default, engine: MarkdownFileSystemEngine = MarkdownFileSystemEngine()) {
        self.fileManager = fileManager
        self.engine = engine
    }

    func replaceLine(_ mutation: ConflictSafeLineMutation) throws -> ConflictSafeWriteResult {
        Self.fileMutationLock.lock()
        defer { Self.fileMutationLock.unlock() }

        let currentModificationDate = try fileModificationDate(for: mutation.fileURL)
        let fileData = try Data(contentsOf: mutation.fileURL, options: [.mappedIfSafe])
        let fileChanged = hasFileChanged(
            currentModificationDate: currentModificationDate,
            expectedModificationDate: mutation.expectedModificationDate
        )

        if fileChanged, try engine.lineHash(in: fileData, lineNumber: mutation.lineNumber) != mutation.expectedLineHash {
            return .conflict
        }

        switch try engine.replacingLine(
            in: fileData,
            lineNumber: mutation.lineNumber,
            expectedLineHash: mutation.expectedLineHash,
            updatedLine: mutation.updatedLine
        ) {
        case .conflict:
            // Line number may have shifted; try a full hash-scan as a fallback.
            let fallbackResult = try engine.replacingLineByHash(
                in: fileData,
                expectedLineHash: mutation.expectedLineHash,
                updatedLine: mutation.updatedLine
            )
            if case .success(let updatedData) = fallbackResult {
                try updatedData.write(to: mutation.fileURL, options: .atomic)
                return .success
            }
            return .conflict
        case .success(let updatedData):
            try updatedData.write(to: mutation.fileURL, options: .atomic)
            return .success
        }
    }

    /// Stages every requested replacement against freshly-read file data before a single file is
    /// touched. If a later write fails, previously written ledgers are restored from their exact
    /// original bytes. This is deliberately centralized here so UI transactions never pretend a
    /// sequential set of line writes is atomic.
    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation]) throws -> ConflictSafeWriteResult {
        try applyTaskTransaction(mutations: mutations, appends: [], deletions: [], inVault: nil)
    }

    func replaceLinesAtomically(_ mutations: [ConflictSafeLineMutation], inVault rootURL: URL) throws -> ConflictSafeWriteResult {
        try applyTaskTransaction(mutations: mutations, appends: [], deletions: [], inVault: Optional(rootURL))
    }

    func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion],
        inVault rootURL: URL
    ) throws -> ConflictSafeWriteResult {
        try applyTaskTransaction(
            mutations: mutations,
            appends: appends,
            deletions: deletions,
            inVault: Optional(rootURL)
        )
    }

    private func applyTaskTransaction(
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion],
        inVault rootURL: URL?
    ) throws -> ConflictSafeWriteResult {
        guard !mutations.isEmpty || !appends.isEmpty || !deletions.isEmpty else { return .success }
        Self.fileMutationLock.lock()
        defer { Self.fileMutationLock.unlock() }

        struct StagedWrite {
            let url: URL
            let original: Data?
            let updated: Data
        }

        // When a coordinated root URL is provided, re-derive file URLs relative to it so
        // that writes land in the correct coordinated location (critical for iCloud).
        let coordinatedMutations: [ConflictSafeLineMutation]
        let coordinatedAppends: [TaskLedgerBatchAppend]
        let coordinatedDeletions: [ConflictSafeLineDeletion]
        if let rootURL {
            let remap = Self.urlRemapper(rootURL: rootURL, mutations: mutations, appends: appends, deletions: deletions)
            coordinatedMutations = remap.mutations
            coordinatedAppends = remap.appends
            coordinatedDeletions = remap.deletions
        } else {
            coordinatedMutations = mutations
            coordinatedAppends = appends
            coordinatedDeletions = deletions
        }

        let grouped = Dictionary(grouping: coordinatedMutations, by: { $0.fileURL.standardizedFileURL })
        let appendGroups = Dictionary(grouping: coordinatedAppends, by: { $0.fileURL.standardizedFileURL })
        let deletionGroups = Dictionary(grouping: coordinatedDeletions, by: { $0.fileURL.standardizedFileURL })
        var staged: [StagedWrite] = []

        let affectedURLs = Set(grouped.keys)
            .union(appendGroups.keys)
            .union(deletionGroups.keys)

        for url in affectedURLs.sorted(by: { $0.path < $1.path }) {
            let fileMutations = grouped[url] ?? []
            let fileDeletions = deletionGroups[url] ?? []
            let existed = fileManager.fileExists(atPath: url.path)
            guard existed || (fileMutations.isEmpty && fileDeletions.isEmpty) else {
                return .conflict
            }
            let original = existed ? try fileManager.dataContents(of: url) : nil
            var updated = original ?? Data()

            let targetedHashes = fileMutations.map(\.expectedLineHash) + fileDeletions.map(\.expectedLineHash)
            guard Set(targetedHashes).count == targetedHashes.count else {
                return .conflict
            }

            for mutation in fileMutations {
                let currentDate = try fileModificationDate(for: url)
                if hasFileChanged(currentModificationDate: currentDate, expectedModificationDate: mutation.expectedModificationDate),
                   try engine.lineHash(in: original ?? Data(), lineNumber: mutation.lineNumber) != mutation.expectedLineHash {
                    return .conflict
                }

                let result = try engine.replacingLine(
                    in: updated,
                    lineNumber: mutation.lineNumber,
                    expectedLineHash: mutation.expectedLineHash,
                    updatedLine: mutation.updatedLine
                )
                switch result {
                case .success(let data): updated = data
                case .conflict:
                    // A line may have moved before this transaction began. Resolve it once
                    // against the staged representation, rejecting duplicate hashes.
                    switch try engine.replacingLineByHash(
                        in: updated,
                        expectedLineHash: mutation.expectedLineHash,
                        updatedLine: mutation.updatedLine
                    ) {
                    case .success(let data): updated = data
                    case .conflict: return .conflict
                    }
                }
            }

            for deletion in fileDeletions.sorted(by: { $0.lineNumber > $1.lineNumber }) {
                let currentDate = try fileModificationDate(for: url)
                if hasFileChanged(currentModificationDate: currentDate, expectedModificationDate: deletion.expectedModificationDate),
                   try engine.lineHash(in: original ?? Data(), lineNumber: deletion.lineNumber) != deletion.expectedLineHash {
                    return .conflict
                }

                switch try engine.deletingLine(
                    in: updated,
                    lineNumber: deletion.lineNumber,
                    expectedLineHash: deletion.expectedLineHash
                ) {
                case .success(let data):
                    updated = data
                case .conflict:
                    switch try engine.deletingLineByHash(
                        in: updated,
                        expectedLineHash: deletion.expectedLineHash
                    ) {
                    case .success(let data): updated = data
                    case .conflict: return .conflict
                    }
                }
            }

            if let fileAppends = appendGroups[url] {
                guard var contents = String(data: updated, encoding: .utf8) else {
                    throw TaskEngineError.invalidTextEncoding
                }
                for append in fileAppends {
                    for line in append.lines {
                        contents = engine.appendingLine(line, to: contents)
                    }
                }
                updated = Data(contents.utf8)
            }
            staged.append(StagedWrite(url: url, original: original, updated: updated))
        }

        let journalURL: URL?
        if let rootURL {
            let entries = try staged.map { write -> VaultTransactionJournal.Entry in
                guard write.url.standardizedFileURL.path.hasPrefix(rootURL.standardizedFileURL.path + "/") else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let relativePath = String(write.url.standardizedFileURL.path.dropFirst(rootURL.standardizedFileURL.path.count + 1))
                return VaultTransactionJournal.Entry(relativePath: relativePath, originalData: write.original, stagedData: write.updated)
            }
            journalURL = try VaultTransactionJournalStore.write(
                VaultTransactionJournal(id: UUID(), state: .prepared, createdAt: Date(), entries: entries),
                in: rootURL
            )
        } else {
            journalURL = nil
        }

        var committed: [StagedWrite] = []
        do {
            for write in staged {
                let directoryURL = write.url.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: directoryURL.path) {
                    try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                }
                committed.append(write)
                try fileManager.writeData(write.updated, to: write.url, atomically: true)
                guard try fileManager.dataContents(of: write.url) == write.updated else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            if let journalURL, let rootURL {
                let committedJournal = VaultTransactionJournal(
                    id: UUID(uuidString: journalURL.deletingPathExtension().lastPathComponent) ?? UUID(),
                    state: .committed,
                    createdAt: Date(),
                    entries: staged.map { write in
                        let relativePath = String(write.url.standardizedFileURL.path.dropFirst(rootURL.standardizedFileURL.path.count + 1))
                        return VaultTransactionJournal.Entry(relativePath: relativePath, originalData: write.original, stagedData: write.updated)
                    }
                )
                _ = try VaultTransactionJournalStore.write(committedJournal, in: rootURL)
                try VaultTransactionJournalStore.remove(journalURL)
            }
            return .success
        } catch {
            for write in committed.reversed() {
                // Do not overwrite a third-party edit made after this transaction's write.
                if let current = try? fileManager.dataContents(of: write.url), current == write.updated {
                    if let original = write.original {
                        try? fileManager.writeData(original, to: write.url, atomically: true)
                    } else {
                        try? fileManager.removeItem(at: write.url)
                    }
                }
            }
            throw error
        }
    }

    func deleteLine(_ deletion: ConflictSafeLineDeletion) throws -> ConflictSafeWriteResult {
        Self.fileMutationLock.lock()
        defer { Self.fileMutationLock.unlock() }

        let currentModificationDate = try fileModificationDate(for: deletion.fileURL)
        let fileData = try Data(contentsOf: deletion.fileURL, options: [.mappedIfSafe])
        let fileChanged = hasFileChanged(
            currentModificationDate: currentModificationDate,
            expectedModificationDate: deletion.expectedModificationDate
        )

        if fileChanged, try engine.lineHash(in: fileData, lineNumber: deletion.lineNumber) != deletion.expectedLineHash {
            return .conflict
        }

        switch try engine.deletingLine(
            in: fileData,
            lineNumber: deletion.lineNumber,
            expectedLineHash: deletion.expectedLineHash
        ) {
        case .conflict:
            // Line number may have shifted (e.g. iCloud sync inserted/removed a preceding
            // line). Fall back to a full hash scan — mirrors the same strategy used in
            // replaceLine above.
            let fallbackResult = try engine.deletingLineByHash(
                in: fileData,
                expectedLineHash: deletion.expectedLineHash
            )
            if case .success(let updatedData) = fallbackResult {
                try updatedData.write(to: deletion.fileURL, options: .atomic)
                return .success
            }
            return .conflict
        case .success(let updatedData):
            try updatedData.write(to: deletion.fileURL, options: .atomic)
            return .success
        }
    }

    func appendLine(_ line: String, to fileURL: URL, expectedModificationDate: Date?) throws -> ConflictSafeWriteResult {
        Self.fileMutationLock.lock()
        defer { Self.fileMutationLock.unlock() }

        let currentModificationDate = try fileModificationDate(for: fileURL)
        if hasFileChanged(currentModificationDate: currentModificationDate, expectedModificationDate: expectedModificationDate) {
            return .conflict
        }

        let existingContents = (try? fileManager.stringContents(of: fileURL)) ?? ""
        let updatedContents = engine.appendingLine(line, to: existingContents)
        try fileManager.writeString(updatedContents, to: fileURL, atomically: true)
        return .success
    }

    func fileModificationDate(for fileURL: URL) throws -> Date? {
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        return attributes[.modificationDate] as? Date
    }

    private func hasFileChanged(currentModificationDate: Date?, expectedModificationDate: Date?) -> Bool {
        guard let expectedModificationDate else { return false }
        guard let currentModificationDate else { return true }
        return abs(currentModificationDate.timeIntervalSince(expectedModificationDate)) > 0.001
    }

    /// Re-derives file URLs from mutations, appends, and deletions so they are relative to
    /// the coordinated root URL provided by `NSFileCoordinator`. When iCloud or another
    /// process redirects the root, this ensures writes target the correct coordinated location.
    private static func urlRemapper(
        rootURL: URL,
        mutations: [ConflictSafeLineMutation],
        appends: [TaskLedgerBatchAppend],
        deletions: [ConflictSafeLineDeletion]
    ) -> (mutations: [ConflictSafeLineMutation], appends: [TaskLedgerBatchAppend], deletions: [ConflictSafeLineDeletion]) {
        func rederived(_ original: URL) -> URL {
            let rootPath = rootURL.standardizedFileURL.path
            let originalPath = original.standardizedFileURL.path
            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            guard originalPath.hasPrefix(rootPrefix) else { return original }
            let relativePath = String(originalPath.dropFirst(rootPrefix.count))
            return rootURL.appendingPathComponent(relativePath)
        }

        let remappedMutations = mutations.map { m in
            ConflictSafeLineMutation(
                fileURL: rederived(m.fileURL),
                lineNumber: m.lineNumber,
                expectedLineHash: m.expectedLineHash,
                expectedModificationDate: m.expectedModificationDate,
                updatedLine: m.updatedLine
            )
        }
        let remappedAppends = appends.map { a in
            TaskLedgerBatchAppend(
                fileURL: rederived(a.fileURL),
                lines: a.lines
            )
        }
        let remappedDeletions = deletions.map { d in
            ConflictSafeLineDeletion(
                fileURL: rederived(d.fileURL),
                lineNumber: d.lineNumber,
                expectedLineHash: d.expectedLineHash,
                expectedModificationDate: d.expectedModificationDate
            )
        }
        return (remappedMutations, remappedAppends, remappedDeletions)
    }
}
