import Foundation

/// A point-in-time export of the rows the owner can currently see on this device.
public struct WorkspaceExport: Encodable, Sendable {
    public enum Format: Equatable, Sendable { case json, csv }
    private struct Row: Encodable, Sendable {
        let kind: EntityKind
        let id: DomainID
        let confirmedRevision: Int64?
        let createdAt: Instant?
        let updatedAt: Instant?
        let pendingState: OutboxState?
        let data: JSONObject
        let columns: [String]

        private enum CodingKeys: String, CodingKey {
            case kind, id, confirmedRevision, createdAt, updatedAt, pendingState, data
        }
    }

    public let version = 1
    public let generatedAt: Instant
    private let rows: [Row]
    public var count: Int { rows.count }

    public init(snapshot: RepositorySnapshot, at time: Instant) {
        generatedAt = time
        let index = ProjectionIndex(snapshot)
        let tasks = index.tasks
        let schedule = index.schedule(for: tasks)
        let visibleIDs = Set(tasks.map(\.id) + schedule.sessions.map(\.id))
        let outbox = Dictionary(grouping: snapshot.outbox, by: \.request.entityId)
        rows = index.visible.filter { $0.kind == .project || visibleIDs.contains($0.id) }.map { entity in
            let data: JSONObject
            let columns: [String]
            switch entity.visibleContent {
            case let .project(project):
                data = project.json
                columns = ["", "", project.title, "", "", "", "", project.planning?.start?.rawValue ?? "", project.planning?.target?.rawValue ?? ""]
            case let .task(task):
                data = task.json
                let date: String, instant: String
                switch task.due {
                case let .date(value): date = value.rawValue; instant = ""
                case let .instant(value): date = ""; instant = value.rawValue
                case nil: date = ""; instant = ""
                }
                columns = [task.projectId?.rawValue ?? "", "", task.title, task.ticketPlanning.state.rawValue, date, instant,
                           task.completedAt?.rawValue ?? "", "", ""]
            case let .session(session):
                data = session.json
                let start: String, end: String
                switch session.timing {
                case let .resolved(a, b, _): start = a.rawValue; end = b.rawValue
                case let .legacyLocalUnresolved(date, _, _, _): start = date.rawValue; end = date.rawValue
                }
                columns = ["", session.taskId.rawValue, "", session.timing.isLegacy ? "unresolved" : "resolved", "", "", "", start, end]
            }
            return Row(kind: entity.kind, id: entity.id, confirmedRevision: entity.confirmedRevision,
                createdAt: entity.confirmed?.metadata.createdAt ?? outbox[entity.id]?.first?.clientCreatedAt,
                updatedAt: entity.confirmed?.metadata.updatedAt, pendingState: index.pending[entity.id],
                data: data, columns: columns)
        }
    }

    public func encoded(as format: Format) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        switch format {
        case .json:
            encoder.outputFormatting.insert(.prettyPrinted)
            return try encoder.encode(self)
        case .csv:
            let header = ["kind", "id", "confirmed_revision", "created_at", "updated_at", "pending_state",
                          "project_id", "task_id", "title", "state", "deadline_date", "deadline_at",
                          "completed_at", "start", "end_or_target", "record_json"]
            let records = try rows.map { row in
                let data = String(decoding: try encoder.encode(row.data), as: UTF8.self)
                let cells = [row.kind.rawValue, row.id.rawValue, row.confirmedRevision.map(String.init) ?? "",
                             row.createdAt?.rawValue ?? "", row.updatedAt?.rawValue ?? "", row.pendingState?.rawValue ?? ""]
                    + row.columns + [data]
                return cells.map(Self.csvCell).joined(separator: ",")
            }
            return Data(([header.joined(separator: ",")] + records).joined(separator: "\r\n").appending("\r\n").utf8)
        }
    }

    private static func csvCell(_ value: String) -> String {
        // Spreadsheet programs may evaluate formula-like titles on import.
        let leading = value.trimmingCharacters(in: .whitespacesAndNewlines).first
        let text = leading.map { "=+-@".contains($0) } == true ? "'" + value : value
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private extension SessionTiming {
    var isLegacy: Bool { if case .legacyLocalUnresolved = self { true } else { false } }
}
