import Foundation

public struct SyncCursorState: Equatable, Codable, Sendable {
    public let cursor: String?
    public let cursorAcquiredAt: Instant?
    public let lastAttemptedAt: Instant?
    public let lastSuccessfulAt: Instant?

    public init(
        cursor: String? = nil,
        cursorAcquiredAt: Instant? = nil,
        lastAttemptedAt: Instant? = nil,
        lastSuccessfulAt: Instant? = nil
    ) {
        self.cursor = cursor
        self.cursorAcquiredAt = cursorAcquiredAt
        self.lastAttemptedAt = lastAttemptedAt
        self.lastSuccessfulAt = lastSuccessfulAt
    }
}

public struct MutationReceipt: Equatable, Codable, Sendable {
    public let confirmedRecord: JSONObject?
    public let receiptId: DomainID
    public let mutationId: DomainID
    public let entityId: DomainID
    public let action: MutationAction
    public let beforeRevision: Int64
    public let afterRevision: Int64
    public let sequence: Int64

    public init(
        receiptId: DomainID,
        mutationId: DomainID,
        entityId: DomainID,
        action: MutationAction,
        beforeRevision: Int64,
        afterRevision: Int64,
        sequence: Int64,
        confirmedRecord: JSONObject? = nil
    ) {
        self.confirmedRecord = confirmedRecord
        self.receiptId = receiptId
        self.mutationId = mutationId
        self.entityId = entityId
        self.action = action
        self.beforeRevision = beforeRevision
        self.afterRevision = afterRevision
        self.sequence = sequence
    }
}

public enum ChangeEventKind: String, Codable, Sendable {
    case upsert
    case tombstone
}

public struct ChangeEvent: Equatable, Sendable {
    public let sequence: Int64
    public let entityId: DomainID
    public let kind: ChangeEventKind
    public let record: DomainRecord

    public init(sequence: Int64, entityId: DomainID, kind: ChangeEventKind, record: DomainRecord) {
        self.sequence = sequence
        self.entityId = entityId
        self.kind = kind
        self.record = record
    }
}

public struct ChangesPage: Equatable, Sendable {
    public let changes: [ChangeEvent]
    public let nextCursor: String
    public let hasMore: Bool

    public init(changes: [ChangeEvent], nextCursor: String, hasMore: Bool) {
        self.changes = changes
        self.nextCursor = nextCursor
        self.hasMore = hasMore
    }
}

public struct SnapshotPage: Equatable, Sendable {
    public let records: [DomainRecord]
    public let nextPageToken: String?
    public let resumeCursor: String?

    public init(records: [DomainRecord], nextPageToken: String?, resumeCursor: String?) {
        self.records = records
        self.nextPageToken = nextPageToken
        self.resumeCursor = resumeCursor
    }
}

public enum SyncError: Error, Equatable, Sendable {
    case cursorExpired // HTTP 410 Gone
    case conflict(code: String, message: String, deletedRevision: Int64?) // HTTP 409
    case permissionRequired(code: String, message: String) // HTTP 403
    case unauthorized // HTTP 401
    case serverError(statusCode: Int, message: String) // HTTP 5xx
    case networkUnavailable(String)
    case rateLimited // HTTP 429
    case invalidPayload(String)
}

public extension DomainRecord {
    init(json: JSONObject) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(JSONValue.object(json))
        let decoder = JSONDecoder()

        if json["taskId"] != nil && json["timing"] != nil {
            self = .session(try decoder.decode(WorkSessionRecord.self, from: data))
        } else if json["notesMarkdown"] != nil {
            self = .project(try decoder.decode(ProjectRecord.self, from: data))
        } else if json["title"] != nil {
            self = .task(try decoder.decode(TaskRecord.self, from: data))
        } else {
            throw RepositoryError.invalidValue("unrecognized domain record kind")
        }
    }
}
