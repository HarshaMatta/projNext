#if DEBUG
import Foundation
import NextDomain
import NextStorage

nonisolated enum SyntheticWorkspaceSeed {
    static let conflictTaskID = try! DomainID("synthetic:task:a")
    static let binding = WorkspaceBinding(subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                                          workspaceId: try! DomainID("synthetic:workspace"))
    static func records() throws -> [DomainRecord] {
        func metadata(_ id: String) -> JSONObject {
            ["id": .string(id), "workspaceId": .string(binding.workspaceId.rawValue), "revision": .integer(1),
             "createdAt": .string("2026-11-04T20:00:00Z"), "updatedAt": .string("2026-11-04T20:00:00Z"),
             "deletedAt": .null, "purgeAfter": .null]
        }
        func decode<T: Decodable>(_ type: T.Type, _ json: JSONObject) throws -> T {
            try JSONDecoder().decode(type, from: JSONEncoder().encode(json))
        }
        let project = try decode(ProjectRecord.self, metadata("synthetic:project").merging(
            ["title": .string("Synthetic project"), "notesMarkdown": .string("Disposable repository fixture"), "palette": .null]) { _, rhs in rhs })
        func task(_ id: String, title: String, project: Bool, completed: Bool, due: JSONValue) throws -> DomainRecord {
            .task(try decode(TaskRecord.self, metadata(id).merging([
                "title": .string(title), "descriptionMarkdown": .string("Synthetic description"),
                "sortKey": .string(completed ? "02" : "01"), "projectId": project ? .string("synthetic:project") : .null,
                "parentId": .null, "status": .string(completed ? "completed" : "open"),
                "completedAt": completed ? .string("2026-11-04T21:00:00Z") : .null, "due": due,
                "priority": .null, "estimateSeconds": .null, "spentSeconds": .null, "tags": .array([]),
                "links": .array([]), "recurrence": .null, "fieldStates": .array([])
            ]) { _, rhs in rhs }))
        }
        func session(_ id: String, task: String, timing: JSONObject) throws -> DomainRecord {
            .session(try decode(WorkSessionRecord.self, metadata(id).merging(
                ["taskId": .string(task), "timing": .object(timing)]) { _, rhs in rhs }))
        }
        return [.project(project),
            try task("synthetic:task:b", title: "Synthetic Inbox task", project: false, completed: false,
                     due: .object(["kind": .string("instant"), "at": .string("2026-11-06T18:00:00Z")])),
            try task("synthetic:task:a", title: "Synthetic plan", project: true, completed: false,
                     due: .object(["kind": .string("date"), "date": .string("2026-11-06")])),
            try task("synthetic:task:c", title: "Synthetic completed task", project: true, completed: true, due: .null),
            try session("synthetic:session:resolved", task: "synthetic:task:a", timing: [
                "kind": .string("resolved"), "startAt": .string("2026-11-05T14:00:00Z"),
                "endAt": .string("2026-11-05T15:00:00Z"), "timeZoneId": .string("America/New_York")]),
            try session("synthetic:session:unresolved", task: "synthetic:task:b", timing: [
                "kind": .string("legacy_local_unresolved"), "localDate": .string("2026-11-01"),
                "startMinute": .integer(90), "endMinute": .integer(120), "timeZoneId": .null])]
    }
    static func open(_ configuration: SyntheticWorkspaceConfiguration) async throws -> SQLiteRepository {
        let root = try configuration.prepareRunRoot()
        let repository = try SQLiteRepository(databaseURL: root.appendingPathComponent("workspace.sqlite"), binding: binding)
        try await repository.seedIfEmpty(records())
        return repository
    }
}
#endif
