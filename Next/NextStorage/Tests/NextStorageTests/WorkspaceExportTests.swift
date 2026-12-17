import Foundation
import Testing
import NextDomain

@Test func workspaceExportContainsStableIDsAndDatesAndNoOtherAccountData() throws {
    let workspace = try DomainID("workspace"), project = try DomainID("p1"), task = try DomainID("t1")
    let now = try Instant("2026-12-15T01:00:00Z")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
    var state = RepositoryState(binding: binding)
    let empty = WorkspaceExport(snapshot: state.snapshot, at: now)
    #expect(empty.count == 0)
    #expect(try String(decoding: empty.encoded(as: .csv), as: UTF8.self).split(separator: "\r\n").count == 1)
    let emptyJSON = try #require(JSONSerialization.jsonObject(with: empty.encoded(as: .json)) as? [String: Any])
    #expect(emptyJSON["version"] as? Int == 1)

    let meta: (DomainID) -> RecordMetadata = { RecordMetadata(id: $0, workspaceId: workspace, revision: 1, createdAt: now, updatedAt: now) }
    let due = try DateOnly("2026-12-20")
    try state.cache([.project(ProjectRecord(metadata: meta(project), content: ProjectContent(title: "Plans", notesMarkdown: "Line 1\nLine 2"))),
                     .task(TaskRecord(metadata: meta(task), content: TaskContent(title: "=1+1", projectId: project, due: .date(due))))])
    let session = try DomainID("s1")
    let end = try Instant("2026-12-15T02:30:00+00:00")
    let start = try Instant("2026-12-15T02:00:00+00:00")
    let command = try MutationRequest(mutationId: DomainID("m1"), workspaceId: workspace, entityId: session, action: "create_session", expectedRevision: 0,
        data: SessionContent(taskId: task, timing: .resolved(startAt: start, endAt: end, timeZoneId: "UTC")).json)
    _ = try state.stage(command, entryId: DomainID("e1"), createdAt: now)

    let export = WorkspaceExport(snapshot: state.snapshot, at: now)
    #expect(export.count == 3)
    let csv = try String(decoding: export.encoded(as: .csv), as: UTF8.self)
    #expect(csv.contains("\"'=1+1\""))
    #expect(csv.contains("\"2026-12-20\""))
    #expect(csv.contains("\"2026-12-15T02:00:00+00:00\""))
    let json = try #require(JSONSerialization.jsonObject(with: export.encoded(as: .json)) as? [String: Any])
    let rows = try #require(json["rows"] as? [[String: Any]])
    #expect(Set(rows.compactMap { $0["id"] as? String }) == ["p1", "t1", "s1"])
    let parent = try #require(rows.first { $0["id"] as? String == "t1" })
    #expect(parent["pendingState"] as? String == "pending")
    let container = try #require(rows.first { $0["id"] as? String == "p1" })
    #expect(container["pendingState"] == nil)
    let draft = try #require(rows.first { $0["id"] as? String == "s1" })
    #expect(draft["pendingState"] as? String == "pending")
    #expect(draft["createdAt"] as? String == now.rawValue)
    #expect(json["subject"] == nil)
}
