import Foundation

/// A projection belongs to one authenticated sign-in generation, including A → B → A.
/// No tokens or credentials are stored in the projection envelope.
public struct WidgetAccountScope: Codable, Equatable, Sendable {
    public let subject: UUID
    public let workspaceId: String
    public let generation: String
    public init(subject: UUID, workspaceId: String, generation: String) {
        self.subject = subject; self.workspaceId = workspaceId; self.generation = generation
    }
    public static func current(in defaults: UserDefaults) -> Self? {
        let generation = defaults.string(forKey: "Next.activeAccountGeneration")
        struct Binding: Decodable { let subject: UUID; let workspaceId: String }
        guard let generation, !generation.isEmpty,
              let bytes = defaults.data(forKey: "Next.authenticatedWorkspaceBinding.v1"),
              let binding = try? JSONDecoder().decode(Binding.self, from: bytes),
              !binding.workspaceId.isEmpty,
              generation == defaults.string(forKey: "Next.activeAccountGeneration") else { return nil }
        return Self(subject: binding.subject, workspaceId: binding.workspaceId, generation: generation)
    }
}

public enum WidgetSnapshotStoreError: Error, Equatable {
    case appGroupContainerUnavailable
    case unsupportedSchema(Int)
    case staleAccountScope
}

public final class WidgetSnapshotStore: @unchecked Sendable {
    public static let defaultAppGroupIdentifier = "group.com.matta.Next"
    public static let defaultFileName = "widget-snapshot.json"
    private struct Envelope: Codable { let scope: WidgetAccountScope?; let snapshot: WidgetSnapshot }
    private let fileURL: URL?
    private let accountDefaults: UserDefaults?
    private let requiresAccountScope: Bool
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let lock = NSLock()

    public convenience init(appGroupIdentifier: String = WidgetSnapshotStore.defaultAppGroupIdentifier) {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        self.init(fileURL: container?.appendingPathComponent(Self.defaultFileName),
                  accountDefaults: UserDefaults(suiteName: appGroupIdentifier), requiresAccountScope: true)
    }

    /// File-only stores support isolated fixtures/legacy serialization. Production
    /// app-group stores always enforce account scope, even if defaults are unavailable.
    public init(fileURL: URL?, accountDefaults: UserDefaults? = nil, requiresAccountScope: Bool = false) {
        self.fileURL = fileURL; self.accountDefaults = accountDefaults
        self.requiresAccountScope = requiresAccountScope || accountDefaults != nil
        encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    }

    public func write(_ snapshot: WidgetSnapshot, scope: WidgetAccountScope? = nil) throws {
        guard let fileURL else { throw WidgetSnapshotStoreError.appGroupContainerUnavailable }
        lock.lock(); defer { lock.unlock() }
        if requiresAccountScope, snapshot != .empty {
            guard let scope, let accountDefaults, scope == WidgetAccountScope.current(in: accountDefaults) else {
                throw WidgetSnapshotStoreError.staleAccountScope
            }
        }
        let data = try (requiresAccountScope || scope != nil)
            ? encoder.encode(Envelope(scope: scope, snapshot: snapshot)) : encoder.encode(snapshot)
        // The original scope remains on disk even if another process switches
        // accounts during replacement. Readers reject that stale publication.
        try data.write(to: fileURL, options: [.atomic])
    }

    public func read() throws -> WidgetSnapshot? {
        guard let fileURL else { throw WidgetSnapshotStoreError.appGroupContainerUnavailable }
        lock.lock(); defer { lock.unlock() }
        let expected = accountDefaults.flatMap(WidgetAccountScope.current)
        if requiresAccountScope && expected == nil { return .empty }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        let snapshot: WidgetSnapshot
        if requiresAccountScope {
            guard let envelope = try? decoder.decode(Envelope.self, from: data), envelope.scope == expected,
                  let accountDefaults, WidgetAccountScope.current(in: accountDefaults) == expected else { return .empty }
            snapshot = envelope.snapshot
        } else if let envelope = try? decoder.decode(Envelope.self, from: data) { snapshot = envelope.snapshot }
        else { snapshot = try decoder.decode(WidgetSnapshot.self, from: data) }
        guard snapshot.schemaVersion == WidgetSnapshot.currentSchemaVersion else {
            throw WidgetSnapshotStoreError.unsupportedSchema(snapshot.schemaVersion)
        }
        return snapshot
    }
}
