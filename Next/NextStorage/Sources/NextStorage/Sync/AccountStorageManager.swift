import Foundation
import NextDomain

public actor AccountStorageManager {
    public let rootDirectory: URL
    private var openRepositories: [WorkspaceBinding: SQLiteRepository] = [:]

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    public static let defaultAppGroupIdentifier = "group.com.matta.Next"

    public static func defaultRootDirectory(appGroupIdentifier: String = defaultAppGroupIdentifier) throws -> URL {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return container.appendingPathComponent("storage", isDirectory: true)
        }
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return appSupport.appendingPathComponent("Next/storage", isDirectory: true)
    }

    public nonisolated func databaseURL(for binding: WorkspaceBinding) -> URL {
        let safeWorkspace = binding.workspaceId.rawValue.replacingOccurrences(of: "/", with: "_")
        let filename = "\(binding.subject.uuidString.lowercased())_\(safeWorkspace).sqlite"
        return rootDirectory.appendingPathComponent(filename)
    }

    public func repository(for binding: WorkspaceBinding) async throws -> SQLiteRepository {
        if let existing = openRepositories[binding] {
            return existing
        }

        let url = databaseURL(for: binding)
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

        let repo = try SQLiteRepository(databaseURL: url, binding: binding)
        openRepositories[binding] = repo
        return repo
    }

    public func closeRepository(for binding: WorkspaceBinding) async throws {
        if let repo = openRepositories.removeValue(forKey: binding) {
            try await repo.close()
        }
    }

    public func closeAll() async throws {
        for (_, repo) in openRepositories {
            try await repo.close()
        }
        openRepositories.removeAll()
    }

    /// Safely transitions active accounts without cross-polluting caches or leaking queued outbox items.
    public func switchAccount(from oldBinding: WorkspaceBinding?, to newBinding: WorkspaceBinding) async throws -> SQLiteRepository {
        if let oldBinding, oldBinding != newBinding {
            try await closeRepository(for: oldBinding)
        }
        return try await repository(for: newBinding)
    }
}
