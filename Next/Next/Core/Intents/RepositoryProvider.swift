import Foundation
import NextCore
import NextDomain
import NextStorage

public protocol RepositoryProviding: Sendable {
    func repository() async throws -> any TaskRepository
    func activeBinding() throws -> WorkspaceBinding
    var isAccountBound: Bool { get }
    var accountGeneration: String? { get }
}

public extension RepositoryProviding {
    var isAccountBound: Bool { true }
    var accountGeneration: String? { nil }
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

    public nonisolated var accountGeneration: String? { bindingStore.generation }

    public func repository() async throws -> any TaskRepository {
        let generation = bindingStore.generation
        let binding = try activeBinding()
        let storageManager = try self.storageManager ?? AccountStorageManager(rootDirectory: AccountStorageManager.defaultRootDirectory())
        self.storageManager = storageManager
        let repository = try await storageManager.repository(for: binding)
        guard generation == bindingStore.generation, binding == (try? activeBinding()) else {
            throw AccountBindingError.signInRequired
        }
        return repository
    }
}

public final class StaticRepositoryProvider: RepositoryProviding, @unchecked Sendable {
    private let repo: any TaskRepository
    private let binding: WorkspaceBinding
    public var isAccountBound: Bool { false }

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

/// Pins an invocation to one sign-in generation, including A → B → A transitions.
/// The old partition may retain a staged write, but cannot publish into a later session.
struct IntentRepositorySession: Sendable {
    let repository: any TaskRepository
    let snapshot: RepositorySnapshot
    private let provider: any RepositoryProviding
    private let binding: WorkspaceBinding?
    private let generation: String?

    var isAccountBound: Bool { provider.isAccountBound }
    var widgetScope: WidgetAccountScope? {
        guard let binding, let generation else { return nil }
        return WidgetAccountScope(subject: binding.subject, workspaceId: binding.workspaceId.rawValue, generation: generation)
    }

    static func open(_ provider: any RepositoryProviding) async throws -> Self {
        let generation = provider.accountGeneration
        let binding = provider.isAccountBound ? try provider.activeBinding() : nil
        let repository = try await provider.repository()
        let snapshot = try await repository.snapshot()
        let session = Self(repository: repository, snapshot: snapshot, provider: provider,
                           binding: binding, generation: generation)
        try session.validate()
        return session
    }

    func validate() throws {
        guard isAccountBound else { return }
        guard generation == provider.accountGeneration,
              binding == (try? provider.activeBinding()), binding == snapshot.binding else {
            throw AccountBindingError.signInRequired
        }
    }

    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws {
        try validate()
        _ = try await repository.stage(request, entryId: entryId, createdAt: createdAt)
        try validate()
    }

    func requireInboxTask(_ task: TaskProjection) throws {
        guard !isAccountBound || (task.content.projectId == nil && task.content.parentId == nil && task.content.recurrence == nil) else {
            throw TaskIntentError.validationFailed("Open Next to change project or recurring tasks. Shortcuts supports one nonrecurring Inbox task.")
        }
    }
}
