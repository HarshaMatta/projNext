import Foundation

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
}
