import Foundation

public enum WorkState: String, CaseIterable, Codable, Sendable {
    case backlog, todo, inProgress = "in_progress", completed
}

public enum CreditBasis: String, Sendable {
    case none, historical, estimate, manual, unknown
}

/// Version 1 is negotiated separately from the legacy task status and sync receipt format.
public struct TicketPlanning: Equatable, Sendable {
    public let state: WorkState
    public let remainingSeconds: Int64?
    public let creditSeconds: Int64?
    public let creditBasis: CreditBasis

    public init(state: WorkState, remainingSeconds: Int64?, creditSeconds: Int64?, creditBasis: CreditBasis) throws {
        guard [remainingSeconds, creditSeconds].compactMap({ $0 }).allSatisfy({ (0...9_007_199_254_740_991).contains($0) }),
              (creditSeconds == nil) == (creditBasis == .unknown || creditBasis == .none),
              state != .completed || creditBasis != .none else { throw RepositoryError.invalidValue("planning effort") }
        self.state = state
        self.remainingSeconds = remainingSeconds
        self.creditSeconds = creditSeconds
        self.creditBasis = creditBasis
    }

    fileprivate init(legacy task: TaskContent) {
        state = task.status == .completed ? .completed : .todo
        remainingSeconds = task.estimateSeconds
        creditSeconds = state == .completed ? task.estimateSeconds : nil
        creditBasis = state == .completed ? (creditSeconds == nil ? .unknown : .historical) : .none
    }

    public var earnedSeconds: Int64? { state == .completed ? creditSeconds : 0 }
    public var outstandingSeconds: Int64? { state == .completed ? 0 : remainingSeconds }

    public func transitioning(to next: WorkState, estimate: Int64?) throws -> Self {
        let capture = next == .completed && creditBasis == .none
        return try Self(state: next, remainingSeconds: remainingSeconds,
                        creditSeconds: capture ? estimate : creditSeconds,
                        creditBasis: capture ? (estimate == nil ? .unknown : .estimate) : creditBasis)
    }

    public func correctedCredit(_ seconds: Int64) throws -> Self {
        guard state == .completed else { throw RepositoryError.invalidValue("open credit") }
        return try Self(state: state, remainingSeconds: remainingSeconds, creditSeconds: seconds, creditBasis: .manual)
    }

    package init(json: JSONObject) throws {
        try json.keysExactly(["version", "state", "remainingSeconds", "creditSeconds", "creditBasis"])
        guard try json.number("version") == 1, let state = WorkState(rawValue: try json.text("state")),
              let basis = CreditBasis(rawValue: try json.text("creditBasis")) else { throw RepositoryError.invalidValue("planning version") }
        try self.init(state: state, remainingSeconds: json.nullable("remainingSeconds") { try $0.integer },
                      creditSeconds: json.nullable("creditSeconds") { try $0.integer }, creditBasis: basis)
    }

    public var json: JSONObject {
        ["version": .integer(1), "state": .string(state.rawValue), "creditBasis": .string(creditBasis.rawValue),
         "remainingSeconds": optionalJSON(remainingSeconds, encode: JSONValue.integer),
         "creditSeconds": optionalJSON(creditSeconds, encode: JSONValue.integer)]
    }
}

public extension TaskContent {
    var ticketPlanning: TicketPlanning { planning ?? TicketPlanning(legacy: self) }
}

public struct ProjectDates: Equatable, Sendable {
    public let start: DateOnly?
    public let target: DateOnly?
    public init(start: DateOnly?, target: DateOnly?) throws {
        if let start, let target, target.rawValue < start.rawValue { throw RepositoryError.invalidValue("project dates") }
        self.start = start
        self.target = target
    }
    package init(json: JSONObject) throws {
        try json.keysExactly(["version", "startDate", "targetDate"])
        guard try json.number("version") == 1 else { throw RepositoryError.invalidValue("planning version") }
        try self.init(start: json.nullable("startDate") { try DateOnly($0.text) },
                      target: json.nullable("targetDate") { try DateOnly($0.text) })
    }
    public var json: JSONObject {
        ["version": .integer(1), "startDate": optionalJSON(start) { .string($0.rawValue) },
         "targetDate": optionalJSON(target) { .string($0.rawValue) }]
    }
}
