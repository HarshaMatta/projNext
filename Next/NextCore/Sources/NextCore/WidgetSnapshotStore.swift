import Foundation

public enum WidgetSnapshotStoreError: Error, Equatable {
    case appGroupContainerUnavailable
    case unsupportedSchema(Int)
}

public final class WidgetSnapshotStore: @unchecked Sendable {
    public static let defaultAppGroupIdentifier = "group.com.matta.Next"
    public static let defaultFileName = "widget-snapshot.json"

    private let fileURL: URL?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let lock = NSLock()

    public convenience init(appGroupIdentifier: String = WidgetSnapshotStore.defaultAppGroupIdentifier) {
        let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        )
        self.init(fileURL: container?.appendingPathComponent(Self.defaultFileName))
    }

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public func write(_ snapshot: WidgetSnapshot) throws {
        guard let fileURL else { throw WidgetSnapshotStoreError.appGroupContainerUnavailable }
        let data = try encoder.encode(snapshot)
        lock.lock()
        defer { lock.unlock() }
        try data.write(to: fileURL, options: [.atomic])
    }

    public func read() throws -> WidgetSnapshot? {
        guard let fileURL else { throw WidgetSnapshotStoreError.appGroupContainerUnavailable }
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let snapshot = try decoder.decode(WidgetSnapshot.self, from: Data(contentsOf: fileURL))
        guard snapshot.schemaVersion == WidgetSnapshot.currentSchemaVersion else {
            throw WidgetSnapshotStoreError.unsupportedSchema(snapshot.schemaVersion)
        }
        return snapshot
    }
}
