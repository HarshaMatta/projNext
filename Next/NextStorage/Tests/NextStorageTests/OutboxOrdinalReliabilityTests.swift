import Foundation
import GRDB
import Testing
import NextDomain
@testable import NextStorage

@Test func exhaustedPersistedOutboxOrdinalFailsAtomicallyAndCanDrain() async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("ordinal.sqlite")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("workspace"))
    let clock = try Instant("2026-12-16T10:00:00Z")
    func request(_ id: String) throws -> MutationRequest {
        try MutationRequest(mutationId: DomainID("mutation-" + id), workspaceId: binding.workspaceId,
            entityId: DomainID("ticket-" + id), action: "create_task", expectedRevision: 0,
            data: ["title": .string("Draft " + id)])
    }
    let initial = try SQLiteRepository(databaseURL: url, binding: binding)
    let oldID = try DomainID("old-entry"), newID = try DomainID("new-entry")
    let original = try await initial.stage(request("old"), entryId: oldID, createdAt: clock)
    try await initial.close()
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { db in
        let bytes = try #require(try Data.fetchOne(db, sql: "SELECT payload FROM next_outbox"))
        var payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        payload["order"] = NSNumber(value: Int64.max - 1)
        try db.execute(sql: "UPDATE next_outbox SET ordinal=?, payload=?",
                       arguments: [Int64.max - 1, try JSONSerialization.data(withJSONObject: payload)])
    }
    let repository = try SQLiteRepository(databaseURL: url, binding: binding)
    let originalSnapshot = try await repository.snapshot()
    await #expect(throws: RepositoryError.invalidValue("outbox insertion order exhausted")) {
        try await repository.stage(request("new"), entryId: newID, createdAt: clock)
    }
    #expect(try await repository.snapshot() == originalSnapshot)
    #expect(try await repository.snapshot().outbox.first?.requestBytes == original.requestBytes)
    try await repository.transition(oldID, to: .conflict, error: nil)
    try await repository.resolveConflict(entryId: oldID, reviewedRevision: 0, decision: .discard)
    _ = try await repository.stage(request("new"), entryId: newID, createdAt: clock)
    #expect(try await repository.snapshot().outbox.map(\.clientEntryId) == [newID])
}
