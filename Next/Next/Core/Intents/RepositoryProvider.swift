import Foundation
import NextDomain
import NextStorage

public protocol RepositoryProviding: Sendable {
    func repository() async throws -> any TaskRepository
    func activeBinding() throws -> WorkspaceBinding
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

    public var generation: String? { defaults.string(forKey: "Next.activeAccountGeneration") }

    private static let accountKey = "Next.authenticatedWorkspaceBinding.v1"

    public func activeBinding() throws -> WorkspaceBinding {
        guard let data = defaults.data(forKey: Self.accountKey),
              let binding = try? JSONDecoder().decode(WorkspaceBinding.self, from: data),
              binding != Self.fallbackBinding else { throw AccountBindingError.signInRequired }
        return binding
    }

    public func saveBinding(_ binding: WorkspaceBinding) throws {
        guard binding != Self.fallbackBinding else { throw AccountBindingError.signInRequired }
        defaults.set(UUID().uuidString, forKey: "Next.activeAccountGeneration")
        defaults.set(try JSONEncoder().encode(binding), forKey: Self.accountKey)
    }

    public func clearBinding() {
        defaults.set(UUID().uuidString, forKey: "Next.activeAccountGeneration")
        defaults.removeObject(forKey: Self.accountKey)
        defaults.removeObject(forKey: Self.subjectKey)
        defaults.removeObject(forKey: Self.workspaceIdKey)
    }
}

public enum AccountBindingError: LocalizedError {
    case signInRequired
    public var errorDescription: String? { "Sign in to open your workspace." }
}

public actor AppGroupRepositoryProvider: RepositoryProviding {
    public static let shared = AppGroupRepositoryProvider()

    private var storageManager: AccountStorageManager?
    private let bindingStore: ActiveBindingStore

    public init(
        storageManager: AccountStorageManager? = nil,
        bindingStore: ActiveBindingStore = .shared
    ) {
        self.bindingStore = bindingStore
        self.storageManager = storageManager
    }

    public nonisolated func activeBinding() throws -> WorkspaceBinding {
        try bindingStore.activeBinding()
    }

    public func repository() async throws -> any TaskRepository {
        let binding = try activeBinding()
        let storageManager = try self.storageManager ?? AccountStorageManager(rootDirectory: AccountStorageManager.defaultRootDirectory())
        self.storageManager = storageManager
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
