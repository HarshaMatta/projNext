import Foundation

public enum TaskDestination: Equatable, Sendable {
    case inbox
    case project(String)
}

public struct CreatedTask: Equatable, Sendable {
    public let id: String
    public let title: String
    public let destination: TaskDestination
    public let markdownLine: String

    public init(id: String, title: String, destination: TaskDestination, markdownLine: String) {
        self.id = id
        self.title = title
        self.destination = destination
        self.markdownLine = markdownLine
    }
}

public protocol TaskLedgerWriting: Sendable {
    func appendTaskLine(_ line: String, destination: TaskDestination) async throws
}

public enum TaskWriterError: Error, Equatable {
    case emptyTitle
}

public struct TaskWriter: Sendable {
    private let ledger: any TaskLedgerWriting
    private let makeID: @Sendable () -> String

    public init(
        ledger: any TaskLedgerWriting,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.ledger = ledger
        self.makeID = makeID
    }

    @discardableResult
    public func createTask(
        title: String,
        destination: TaskDestination = .inbox,
        scheduledDate: String? = nil,
        scheduledTimeWindow: String? = nil
    ) async throws -> CreatedTask {
        let normalized = title
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { throw TaskWriterError.emptyTitle }
        let id = makeID()
        let date = Self.normalizedMetadata(scheduledDate)
        let time = Self.normalizedMetadata(scheduledTimeWindow)
        var line = "- [ ] \(normalized)"
        if let date {
            line += " [date: \(date)]"
        }
        if let time {
            line += " [time: \(time)]"
        }
        line += date != nil && time != nil ? " [status: scheduled]" : " [status: active]"
        line += " <!-- id: \(id) -->"
        try await ledger.appendTaskLine(line, destination: destination)
        return CreatedTask(id: id, title: normalized, destination: destination, markdownLine: line)
    }

    private static func normalizedMetadata(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
