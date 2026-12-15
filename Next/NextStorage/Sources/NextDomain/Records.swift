import Foundation

public enum FieldName: String, Codable, Sendable, Hashable {
    case title, descriptionMarkdown, status, due, priority, estimateSeconds, spentSeconds, tags, links
    case projectId, parentId, sortKey, recurrence, sessionTiming
}
public enum WriterKind: String, Codable, Sendable { case owner, assistant, system, `import` }

public struct FieldState: Equatable, Sendable, Codable {
    public let field: FieldName, lastWriterKind: WriterKind
    public let lastMutationId: DomainID?
    public let isProtected: Bool
    public let protectedAt: Instant?
    public init(
        field: FieldName,
        lastWriterKind: WriterKind,
        lastMutationId: DomainID? = nil,
        isProtected: Bool = false,
        protectedAt: Instant? = nil
    ) {
        self.field = field
        self.lastWriterKind = lastWriterKind
        self.lastMutationId = lastMutationId
        self.isProtected = isProtected
        self.protectedAt = protectedAt
    }
    package init(json: JSONObject) throws {
        try json.keysExactly(["field", "lastWriterKind", "lastMutationId", "protected", "protectedAt"])
        guard let field = FieldName(rawValue: try json.text("field")), let writer = WriterKind(rawValue: try json.text("lastWriterKind")),
              case let .bool(protected) = try json.required("protected") else { throw RepositoryError.invalidValue("field state") }
        self.field = field; lastWriterKind = writer; isProtected = protected
        lastMutationId = try json.nullable("lastMutationId") { try DomainID($0.text) }
        protectedAt = try json.nullable("protectedAt") { try Instant($0.text) }
    }
    package var json: JSONObject {
        ["field": .string(field.rawValue), "lastWriterKind": .string(lastWriterKind.rawValue),
         "lastMutationId": optionalJSON(lastMutationId) { .string($0.rawValue) }, "protected": .bool(isProtected),
         "protectedAt": optionalJSON(protectedAt) { .string($0.rawValue) }]
    }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

public struct TaskRecord: Equatable, Sendable, Codable {
    public let metadata: RecordMetadata
    public let content: TaskContent
    public let fieldStates: [FieldState]
    public init(metadata: RecordMetadata, content: TaskContent, fieldStates: [FieldState] = []) {
        self.metadata = metadata
        self.content = content
        self.fieldStates = fieldStates
    }
    public init(from decoder: any Decoder) throws {
        let json = try JSONValue(from: decoder).object
        try json.keysExactly(RecordMetadata.keys.union(TaskContent.keys).union(json["planning"] == nil ? [] : ["planning"]).union(["fieldStates"]))
        metadata = try RecordMetadata(json: json)
        content = try TaskContent(json: json.filter { TaskContent.keys.contains($0.key) || $0.key == "planning" })
        fieldStates = try json.required("fieldStates").array.map { try FieldState(json: $0.object) }
        guard Set(fieldStates.map(\.field)).count == fieldStates.count else { throw RepositoryError.invalidValue("duplicate field state") }
    }
    public func encode(to encoder: any Encoder) throws {
        var json = metadata.json.merging(content.json) { _, rhs in rhs }
        json["fieldStates"] = .array(fieldStates.map { .object($0.json) }); try JSONValue.object(json).encode(to: encoder)
    }
}

public struct ProjectRecord: Equatable, Sendable, Codable {
    public let metadata: RecordMetadata
    public let content: ProjectContent
    public init(metadata: RecordMetadata, content: ProjectContent) {
        self.metadata = metadata
        self.content = content
    }
    public init(from decoder: any Decoder) throws {
        let json = try JSONValue(from: decoder).object
        try json.keysExactly(RecordMetadata.keys.union(ProjectContent.keys).union(json["planning"] == nil ? [] : ["planning"])); metadata = try RecordMetadata(json: json)
        content = try ProjectContent(json: json.filter { ProjectContent.keys.contains($0.key) || $0.key == "planning" })
    }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(metadata.json.merging(content.json) { _, rhs in rhs }).encode(to: encoder) }
}

public struct WorkSessionRecord: Equatable, Sendable, Codable {
    public let metadata: RecordMetadata
    public let content: SessionContent
    public init(metadata: RecordMetadata, content: SessionContent) {
        self.metadata = metadata
        self.content = content
    }
    public init(from decoder: any Decoder) throws {
        let json = try JSONValue(from: decoder).object
        try json.keysExactly(RecordMetadata.keys.union(SessionContent.keys)); metadata = try RecordMetadata(json: json)
        content = try SessionContent(json: json.filter { SessionContent.keys.contains($0.key) })
    }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(metadata.json.merging(content.json) { _, rhs in rhs }).encode(to: encoder) }
}

public enum EntityContent: Equatable, Sendable, Codable {
    case task(TaskContent), project(ProjectContent), session(SessionContent)
    public var kind: EntityKind { switch self { case .task: .task; case .project: .project; case .session: .workSession } }
}

public enum DomainRecord: Equatable, Sendable, Codable {
    case task(TaskRecord), project(ProjectRecord), session(WorkSessionRecord)
    public var metadata: RecordMetadata { switch self { case let .task(v): v.metadata; case let .project(v): v.metadata; case let .session(v): v.metadata } }
    public var content: EntityContent { switch self { case let .task(v): .task(v.content); case let .project(v): .project(v.content); case let .session(v): .session(v.content) } }
    public var kind: EntityKind { content.kind }
}
