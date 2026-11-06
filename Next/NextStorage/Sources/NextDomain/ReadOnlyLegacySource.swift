import Foundation

/// Explicitly caller-selected read-only source. This never invokes V1 load/sanitize/recovery.
public enum ReadOnlyLegacySource {
    public static func capture(_ root: URL) throws -> [ImportArtifact] {
        try capture(root, afterFirstRead: nil)
    }
    static func capture(_ root: URL, afterFirstRead: (() throws -> Void)?) throws -> [ImportArtifact] {
        let first = try read(root)
        try afterFirstRead?()
        let second = try read(root)
        guard first.map(\.relativePath) == second.map(\.relativePath),
              zip(first, second).allSatisfy({ $0.bytes == $1.bytes && $0.observedModifiedAt == $1.observedModifiedAt }) else {
            throw LegacyImportError.staleSource
        }
        return first
    }
    private static func read(_ source: URL) throws -> [ImportArtifact] {
        guard source.isFileURL else { throw LegacyImportError.invalidBundle("source URL") }
        let root = source.standardizedFileURL
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw LegacyImportError.invalidBundle("source directory/symlink")
        }
        var traversalError: Error?
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [], errorHandler: { _, error in traversalError = error; return false }) else {
            throw LegacyImportError.invalidBundle("unreadable source directory")
        }
        var artifacts: [ImportArtifact] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
            guard values.isSymbolicLink != true, url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") else {
                throw LegacyImportError.invalidBundle("symlink or escaping source")
            }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { throw LegacyImportError.invalidBundle("non-regular source") }
            let relative = String(url.path.dropFirst(root.path.count + 1))
            let bytes = try Data(contentsOf: url)
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let modified = try values.contentModificationDate.map { try Instant(formatter.string(from: $0)) }
            artifacts.append(ImportArtifact(id: ImportEncoding.freshID(), relativePath: relative, bytes: bytes, observedModifiedAt: modified))
        }
        if let traversalError { throw traversalError }
        return artifacts.sorted { $0.relativePath < $1.relativePath }
    }
}
