import Foundation

public enum TaskStatus: String, Codable, Sendable { case open, completed }
public enum Priority: String, Codable, Sendable { case p1 = "P1", p2 = "P2", p3 = "P3", p4 = "P4" }
public enum RecurrenceFrequency: String, Codable, Sendable { case daily, weekly, monthly, yearly }
public enum RecurrenceAnchor: String, Codable, Sendable { case scheduled, completion }
public enum EntityKind: String, Codable, Hashable, Sendable { case task, project, workSession = "work_session" }

public enum DueValue: Equatable, Sendable, Codable {
    case date(DateOnly), instant(Instant)
    package init(json: JSONObject) throws {
        switch try json.text("kind") {
        case "date": try json.keysExactly(["kind", "date"]); self = .date(try DateOnly(json.text("date")))
        case "instant": try json.keysExactly(["kind", "at"]); self = .instant(try Instant(json.text("at")))
        default: throw RepositoryError.invalidValue("due kind")
        }
    }
    package var json: JSONObject {
        switch self {
        case let .date(v): ["kind": .string("date"), "date": .string(v.rawValue)]
        case let .instant(v): ["kind": .string("instant"), "at": .string(v.rawValue)]
        }
    }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

public enum RecurrenceMembership: Equatable, Sendable, Codable {
    case linked(ruleId: DomainID, occurrenceKey: String, occurrenceIndex: Int64)
    case legacyUnlinked(frequency: RecurrenceFrequency, anchor: RecurrenceAnchor, timeZoneId: String?)
    package init(json: JSONObject) throws {
        switch try json.text("kind") {
        case "linked":
            try json.keysExactly(["kind", "ruleId", "occurrenceKey", "occurrenceIndex"])
            let index = try json.number("occurrenceIndex"), key = try json.text("occurrenceKey")
            guard index >= 0, !key.isEmpty else { throw RepositoryError.invalidValue("occurrence") }
            self = .linked(ruleId: try json.id("ruleId"), occurrenceKey: key, occurrenceIndex: index)
        case "legacy_unlinked":
            try json.keysExactly(["kind", "frequency", "anchor", "timeZoneId"])
            guard let frequency = RecurrenceFrequency(rawValue: try json.text("frequency")),
                  let anchor = RecurrenceAnchor(rawValue: try json.text("anchor")) else { throw RepositoryError.invalidValue("legacy recurrence") }
            let zone = try json.nullable("timeZoneId") { try $0.text }
            guard zone == nil || !zone!.isEmpty else { throw RepositoryError.invalidValue("legacy zone") }
            self = .legacyUnlinked(frequency: frequency, anchor: anchor, timeZoneId: zone)
        default: throw RepositoryError.invalidValue("recurrence kind")
        }
    }
    package var json: JSONObject {
        switch self {
        case let .linked(rule, key, index): ["kind": .string("linked"), "ruleId": .string(rule.rawValue), "occurrenceKey": .string(key), "occurrenceIndex": .integer(index)]
        case let .legacyUnlinked(frequency, anchor, zone): ["kind": .string("legacy_unlinked"), "frequency": .string(frequency.rawValue), "anchor": .string(anchor.rawValue), "timeZoneId": optionalJSON(zone, encode: JSONValue.string)]
        }
    }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

public enum SessionTiming: Equatable, Sendable, Codable {
    case resolved(startAt: Instant, endAt: Instant, timeZoneId: String)
    case legacyLocalUnresolved(localDate: DateOnly, startMinute: Int64, endMinute: Int64, timeZoneId: String?)
    package init(json: JSONObject) throws {
        switch try json.text("kind") {
        case "resolved":
            try json.keysExactly(["kind", "startAt", "endAt", "timeZoneId"])
            let start = try Instant(json.text("startAt")), end = try Instant(json.text("endAt")), zone = try json.text("timeZoneId")
            guard end.date > start.date, TimeZone(identifier: zone) != nil else { throw RepositoryError.invalidValue("resolved interval") }
            self = .resolved(startAt: start, endAt: end, timeZoneId: zone)
        case "legacy_local_unresolved":
            try json.keysExactly(["kind", "localDate", "startMinute", "endMinute", "timeZoneId"])
            let start = try json.number("startMinute"), end = try json.number("endMinute")
            let zone = try json.nullable("timeZoneId") { try $0.text }
            guard (0...1439).contains(start), (1...1440).contains(end), end > start,
                  zone == nil || !zone!.isEmpty else { throw RepositoryError.invalidValue("legacy interval") }
            self = .legacyLocalUnresolved(localDate: try DateOnly(json.text("localDate")), startMinute: start, endMinute: end, timeZoneId: zone)
        default: throw RepositoryError.invalidValue("session timing kind")
        }
    }
    package var json: JSONObject {
        switch self {
        case let .resolved(start, end, zone): ["kind": .string("resolved"), "startAt": .string(start.rawValue), "endAt": .string(end.rawValue), "timeZoneId": .string(zone)]
        case let .legacyLocalUnresolved(date, start, end, zone): ["kind": .string("legacy_local_unresolved"), "localDate": .string(date.rawValue), "startMinute": .integer(start), "endMinute": .integer(end), "timeZoneId": optionalJSON(zone, encode: JSONValue.string)]
        }
    }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

/// Server-derived metadata remains separate from local drafts. Local edits never manufacture it.
public struct RecordMetadata: Equatable, Sendable, Codable {
    public let id: DomainID, workspaceId: DomainID
    public let revision: Int64
    public let createdAt: Instant, updatedAt: Instant
    public let deletedAt: Instant?, purgeAfter: Instant?
    package static let keys: Set<String> = ["id", "workspaceId", "revision", "createdAt", "updatedAt", "deletedAt", "purgeAfter"]
    public init(
        id: DomainID,
        workspaceId: DomainID,
        revision: Int64,
        createdAt: Instant,
        updatedAt: Instant,
        deletedAt: Instant? = nil,
        purgeAfter: Instant? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.purgeAfter = purgeAfter
    }
    package init(json: JSONObject) throws {
        id = try json.id("id"); workspaceId = try json.id("workspaceId"); revision = try json.number("revision")
        guard revision > 0 else { throw RepositoryError.invalidValue("revision") }
        createdAt = try Instant(json.text("createdAt")); updatedAt = try Instant(json.text("updatedAt"))
        deletedAt = try json.nullable("deletedAt") { try Instant($0.text) }; purgeAfter = try json.nullable("purgeAfter") { try Instant($0.text) }
    }
    package var json: JSONObject {
        ["id": .string(id.rawValue), "workspaceId": .string(workspaceId.rawValue), "revision": .integer(revision),
         "createdAt": .string(createdAt.rawValue), "updatedAt": .string(updatedAt.rawValue),
         "deletedAt": optionalJSON(deletedAt) { .string($0.rawValue) }, "purgeAfter": optionalJSON(purgeAfter) { .string($0.rawValue) }]
    }
}

public struct TaskContent: Equatable, Sendable, Codable {
    public let title: String, descriptionMarkdown: String, sortKey: String
    public let projectId: DomainID?, parentId: DomainID?
    public let status: TaskStatus
    public let planning: TicketPlanning?
    public let completedAt: Instant?
    public let due: DueValue?
    public let priority: Priority?
    public let estimateSeconds: Int64?, spentSeconds: Int64?
    public let tags: [String], links: [String]
    public let recurrence: RecurrenceMembership?
    package static let keys: Set<String> = ["title", "descriptionMarkdown", "sortKey", "projectId", "parentId", "status", "completedAt", "due", "priority", "estimateSeconds", "spentSeconds", "tags", "links", "recurrence"]
    public init(
        title: String,
        descriptionMarkdown: String = "",
        sortKey: String = "ui1:0001",
        projectId: DomainID? = nil,
        parentId: DomainID? = nil,
        status: TaskStatus = .open,
        completedAt: Instant? = nil,
        due: DueValue? = nil,
        priority: Priority? = nil,
        estimateSeconds: Int64? = nil,
        spentSeconds: Int64? = nil,
        tags: [String] = [],
        links: [String] = [],
        recurrence: RecurrenceMembership? = nil
    ) {
        self.title = title
        self.descriptionMarkdown = descriptionMarkdown
        self.sortKey = sortKey
        self.projectId = projectId
        self.parentId = parentId
        self.status = status
        self.planning = nil
        self.completedAt = completedAt
        self.due = due
        self.priority = priority
        self.estimateSeconds = estimateSeconds
        self.spentSeconds = spentSeconds
        self.tags = tags
        self.links = links
        self.recurrence = recurrence
    }
    package init(json: JSONObject) throws {
        try json.keysExactly(json["planning"] == nil ? Self.keys : Self.keys.union(["planning"]))
        title = try nonblank(json.text("title")); descriptionMarkdown = try json.text("descriptionMarkdown"); sortKey = try json.text("sortKey")
        guard !sortKey.isEmpty else { throw RepositoryError.invalidValue("sort key") }
        projectId = try json.nullable("projectId") { try DomainID($0.text) }; parentId = try json.nullable("parentId") { try DomainID($0.text) }
        guard let status = TaskStatus(rawValue: try json.text("status")) else { throw RepositoryError.invalidValue("status") }; self.status = status
        completedAt = try json.nullable("completedAt") { try Instant($0.text) }; due = try json.nullable("due") { try DueValue(json: $0.object) }
        priority = try json.nullable("priority") { value in guard let p = Priority(rawValue: try value.text) else { throw RepositoryError.invalidValue("priority") }; return p }
        estimateSeconds = try json.nullable("estimateSeconds") { try $0.integer }; spentSeconds = try json.nullable("spentSeconds") { try $0.integer }
        guard estimateSeconds == nil || estimateSeconds! > 0, spentSeconds == nil || spentSeconds! >= 0 else { throw RepositoryError.invalidValue("effort") }
        tags = try json.required("tags").array.map { try $0.text }; links = try json.required("links").array.map { try $0.text }
        guard links.allSatisfy({ URL(string: $0)?.scheme != nil && $0.rangeOfCharacter(from: .whitespacesAndNewlines) == nil }) else { throw RepositoryError.invalidValue("link") }
        recurrence = try json.nullable("recurrence") { try RecurrenceMembership(json: $0.object) }
        planning = try json["planning"].map { try TicketPlanning(json: $0.object) }
        if let planning, (planning.state == .completed) != (status == .completed) { throw RepositoryError.invalidValue("planning status") }
    }
    package var json: JSONObject {
        var result = legacyJSON
        if let planning { result["planning"] = .object(planning.json) }
        return result
    }
    private var legacyJSON: JSONObject {
        ["title": .string(title), "descriptionMarkdown": .string(descriptionMarkdown), "sortKey": .string(sortKey),
         "projectId": optionalJSON(projectId) { .string($0.rawValue) }, "parentId": optionalJSON(parentId) { .string($0.rawValue) },
         "status": .string(status.rawValue), "completedAt": optionalJSON(completedAt) { .string($0.rawValue) },
         "due": optionalJSON(due) { .object($0.json) }, "priority": optionalJSON(priority) { .string($0.rawValue) },
         "estimateSeconds": optionalJSON(estimateSeconds, encode: JSONValue.integer), "spentSeconds": optionalJSON(spentSeconds, encode: JSONValue.integer),
         "tags": .array(tags.map(JSONValue.string)), "links": .array(links.map(JSONValue.string)), "recurrence": optionalJSON(recurrence) { .object($0.json) }]
    }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

public extension TaskContent {
    /// Match user-visible workspace terms. Searches do not write fields or send them off-device.
    func matchesSearch(_ query: String, projectTitle: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let searchable = [title, projectTitle, descriptionMarkdown] + tags
        return terms.allSatisfy { term in
            searchable.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
        }
    }
}

public struct ProjectContent: Equatable, Sendable, Codable {
    public let title: String, notesMarkdown: String
    public let palette: String?
    public let planning: ProjectDates?
    package static let keys: Set<String> = ["title", "notesMarkdown", "palette"]
    public init(title: String, notesMarkdown: String = "", palette: String? = nil) {
        self.title = title
        self.notesMarkdown = notesMarkdown
        self.palette = palette
        self.planning = nil
    }
    package init(json: JSONObject) throws {
        try json.keysExactly(json["planning"] == nil ? Self.keys : Self.keys.union(["planning"])); title = try nonblank(json.text("title")); notesMarkdown = try json.text("notesMarkdown")
        palette = try json.nullable("palette") { try $0.text }
        planning = try json["planning"].map { try ProjectDates(json: $0.object) }
    }
    package var json: JSONObject {
        var result = legacyJSON
        if let planning { result["planning"] = .object(planning.json) }
        return result
    }
    private var legacyJSON: JSONObject { ["title": .string(title), "notesMarkdown": .string(notesMarkdown), "palette": optionalJSON(palette, encode: JSONValue.string)] }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}

public struct SessionContent: Equatable, Sendable, Codable {
    public let taskId: DomainID
    public let timing: SessionTiming
    package static let keys: Set<String> = ["taskId", "timing"]
    public init(taskId: DomainID, timing: SessionTiming) {
        self.taskId = taskId
        self.timing = timing
    }
    package init(json: JSONObject) throws { try json.keysExactly(Self.keys); taskId = try json.id("taskId"); timing = try SessionTiming(json: json.required("timing").object) }
    package var json: JSONObject { ["taskId": .string(taskId.rawValue), "timing": .object(timing.json)] }
    public init(from decoder: any Decoder) throws { try self.init(json: JSONValue(from: decoder).object) }
    public func encode(to encoder: any Encoder) throws { try JSONValue.object(json).encode(to: encoder) }
}
