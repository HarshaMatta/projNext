import Foundation

public enum RepositoryError: Error, Equatable, Sendable {
    case invalidValue(String)
    case bindingMismatch
    case unrecognizedDatabase
    case identityCollision
    case missingReference
    case revisionConflict
    case inconsistentRevision
    case entityDeleted
    case pendingMutationRequiresReconciliation
    case payloadMismatch
    case entryNotFound
    case invalidTransition
    case unsupportedOperation(String)
}

/// NX-005 IDs are opaque strings, not UUID-only values or source-file positions.
public struct DomainID: RawRepresentable, Hashable, Codable, Sendable, Comparable {
    public let rawValue: String
    public init?(rawValue: String) {
        guard rawValue.range(of: "^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$", options: .regularExpression) == rawValue.startIndex..<rawValue.endIndex else { return nil }
        self.rawValue = rawValue
    }
    public init(_ value: String) throws {
        guard let id = Self(rawValue: value) else { throw RepositoryError.invalidValue("identifier") }
        self = id
    }
    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer(); try container.encode(rawValue)
    }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct DateOnly: Hashable, Codable, Sendable {
    public let rawValue: String
    public init(_ value: String) throws {
        guard value.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) == value.startIndex..<value.endIndex else { throw RepositoryError.invalidValue("date") }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard parts.count == 3, parts[0] > 0,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              calendar.component(.year, from: date) == parts[0], calendar.component(.month, from: date) == parts[1],
              calendar.component(.day, from: date) == parts[2] else { throw RepositoryError.invalidValue("date") }
        rawValue = value
    }
    public init(from decoder: any Decoder) throws { try self.init(decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
}

/// Preserve the wire spelling/precision; this value never silently chooses a device timezone.
public struct Instant: Hashable, Codable, Sendable, Comparable {
    public let rawValue: String
    public let date: Date
    public init(_ value: String) throws {
        guard value.range(of: "(Z|[+-][0-9]{2}:[0-9]{2})$", options: .regularExpression) != nil,
              let parsed = Self.parse(value) else { throw RepositoryError.invalidValue("instant") }
        rawValue = value
        date = parsed
    }
    public init(date: Date, fractionalSeconds: Bool = false) {
        rawValue = date.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: fractionalSeconds))
        // Use the same resolution as the wire value, including whole-second writes.
        self.date = Self.parse(rawValue) ?? date
    }
    public static func now(fractionalSeconds: Bool = false) -> Instant {
        Instant(date: Date(), fractionalSeconds: fractionalSeconds)
    }
    private final class Parsers {
        let fractional = ISO8601DateFormatter()
        let whole = ISO8601DateFormatter()

        init() {
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            whole.formatOptions = [.withInternetDateTime]
        }
    }

    private static func parse(_ value: String) -> Date? {
        // SQLite decodes many instants in one repository operation. Retain the
        // exact Foundation parsers per thread so formatting state is not shared.
        let cache = Thread.current.threadDictionary
        let key = "NextDomain.Instant.parsers"
        let parsers: Parsers
        if let existing = cache[key] as? Parsers {
            parsers = existing
        } else {
            parsers = Parsers()
            cache[key] = parsers
        }
        return parsers.fractional.date(from: value) ?? parsers.whole.date(from: value)
    }
    public init(from decoder: any Decoder) throws { try self.init(decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public static func == (lhs: Instant, rhs: Instant) -> Bool { lhs.rawValue == rhs.rawValue }
    public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    public static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.date < rhs.date }
}

public typealias JSONObject = [String: JSONValue]

/// Supported native mutations contain safe integers, not arbitrary floating-point JSON.
public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), integer(Int64), string(String), array([JSONValue]), object(JSONObject)
    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self), v.magnitude <= 9_007_199_254_740_991 { self = .integer(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else if let v = try? c.decode(JSONObject.self) { self = .object(v) }
        else { throw RepositoryError.invalidValue("unsupported JSON value") }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(v): try c.encode(v)
        case let .integer(v):
            guard v.magnitude <= 9_007_199_254_740_991 else { throw RepositoryError.invalidValue("unsafe integer") }
            try c.encode(v)
        case let .string(v): try c.encode(v)
        case let .array(v): try c.encode(v)
        case let .object(v): try c.encode(v)
        }
    }
    package var object: JSONObject { get throws { guard case let .object(v) = self else { throw RepositoryError.invalidValue("object") }; return v } }
    package var text: String { get throws { guard case let .string(v) = self else { throw RepositoryError.invalidValue("string") }; return v } }
    package var integer: Int64 { get throws { guard case let .integer(v) = self, v.magnitude <= 9_007_199_254_740_991 else { throw RepositoryError.invalidValue("integer") }; return v } }
    package var array: [JSONValue] { get throws { guard case let .array(v) = self else { throw RepositoryError.invalidValue("array") }; return v } }
}

package extension Dictionary where Key == String, Value == JSONValue {
    func required(_ key: String) throws -> JSONValue {
        guard let value = self[key] else { throw RepositoryError.invalidValue("missing " + key) }; return value
    }
    func text(_ key: String) throws -> String { try required(key).text }
    func id(_ key: String) throws -> DomainID { try DomainID(text(key)) }
    func number(_ key: String) throws -> Int64 { try required(key).integer }
    func nullable<T>(_ key: String, parse: (JSONValue) throws -> T) throws -> T? {
        let value = try required(key); return value == .null ? nil : try parse(value)
    }
    func keysExactly(_ keys: Set<String>) throws {
        guard Set(self.keys) == keys else { throw RepositoryError.invalidValue("record fields") }
    }
}

package func nonblank(_ value: String) throws -> String {
    guard value.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil else { throw RepositoryError.invalidValue("blank title") }; return value
}
package func optionalJSON<T>(_ value: T?, encode: (T) -> JSONValue) -> JSONValue { value.map(encode) ?? .null }
package func wireObject(_ value: some Encodable) throws -> JSONObject {
    let data = try JSONEncoder().encode(value); return try JSONDecoder().decode(JSONValue.self, from: data).object
}
