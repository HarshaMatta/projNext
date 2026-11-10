import Foundation
import NextDomain
import NextStorage

public protocol RepositoryProviding: Sendable {
    func repository() async throws -> any TaskRepository
    func activeBinding() -> WorkspaceBinding
}

public struct ActiveBindingStore: Sendable {
    public static let shared = ActiveBindingStore()

    private let defaults: UserDefaults
    private static let subjectKey = "Next.activeWorkspaceBinding.subject"
    private static let workspaceIdKey = "Next.activeWorkspaceBinding.workspaceId"

    public static let fallbackBinding = WorkspaceBinding(
        subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        workspaceId: try! DomainID("workspace-demo")
    )

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? (UserDefaults(suiteName: AccountStorageManager.defaultAppGroupIdentifier) ?? .standard)
    }

    public func activeBinding() -> WorkspaceBinding {
        guard let subjectString = defaults.string(forKey: Self.subjectKey),
              let subject = UUID(uuidString: subjectString),
              let wsString = defaults.string(forKey: Self.workspaceIdKey),
              let workspaceId = try? DomainID(wsString)
        else {
            return Self.fallbackBinding
        }
        return WorkspaceBinding(subject: subject, workspaceId: workspaceId)
    }

    public func saveBinding(_ binding: WorkspaceBinding) {
        defaults.set(binding.subject.uuidString, forKey: Self.subjectKey)
        defaults.set(binding.workspaceId.rawValue, forKey: Self.workspaceIdKey)
    }

    public func clearBinding() {
        defaults.removeObject(forKey: Self.subjectKey)
        defaults.removeObject(forKey: Self.workspaceIdKey)
    }
}

public final class AppGroupRepositoryProvider: RepositoryProviding, @unchecked Sendable {
    public static let shared = AppGroupRepositoryProvider()

    private let storageManager: AccountStorageManager
    private let bindingStore: ActiveBindingStore

    public init(
        storageManager: AccountStorageManager? = nil,
        bindingStore: ActiveBindingStore = .shared
    ) {
        self.bindingStore = bindingStore
        if let storageManager {
            self.storageManager = storageManager
        } else {
            let root = (try? AccountStorageManager.defaultRootDirectory())
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("NextStorageFallback")
            self.storageManager = AccountStorageManager(rootDirectory: root)
        }
    }

    public func activeBinding() -> WorkspaceBinding {
        bindingStore.activeBinding()
    }

    public func repository() async throws -> any TaskRepository {
        let binding = activeBinding()
        return try await storageManager.repository(for: binding)
    }
}

public final class StaticRepositoryProvider: RepositoryProviding, @unchecked Sendable {
    private let repo: any TaskRepository
    private let binding: WorkspaceBinding

    public init(repository: any TaskRepository, binding: WorkspaceBinding? = nil) {
        self.repo = repository
        self.binding = binding ?? ActiveBindingStore.fallbackBinding
    }

    public func activeBinding() -> WorkspaceBinding {
        binding
    }

    public func repository() async throws -> any TaskRepository {
        repo
    }
}
