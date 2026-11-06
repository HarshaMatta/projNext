import Foundation
import GRDB
import Testing
import NextDomain
import NextStorage

private func id(_ value: String) throws -> DomainID { try DomainID(value) }
private func binding(_ workspace: String = "workspace-demo", subject: UUID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!) throws -> WorkspaceBinding {
    WorkspaceBinding(subject: subject, workspaceId: try id(workspace))
}
private func instant() throws -> Instant { try Instant("2026-11-04T20:00:00Z") }
private func create(_ entity: String, mutation: String, title: String = "Synthetic café") throws -> MutationRequest {
    try MutationRequest(mutationId: id(mutation), workspaceId: id("workspace-demo"), entityId: id(entity), action: "create_task", expectedRevision: 0, data: ["title": .string(title)])
}
private func directory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("NextStorageTests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
}
private func expect(_ expected: RepositoryError, _ operation: () async throws -> Void) async {
    do { try await operation(); Issue.record("Expected repository error: \(expected)") }
    catch let actual as RepositoryError { #expect(actual == expected) }
    catch { Issue.record("Unexpected error: \(error)") }
}

@Test func pendingDraftAndExactRequestSurviveRestartAndUncertainSend() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), scope = try binding()
    let first = try SQLiteRepository(databaseURL: url, binding: scope)
    let request = try create("local:task", mutation: "mutation:1", title: "Café 🧭\nkept")
    let item = try await first.stage(request, entryId: id("entry:1"), createdAt: instant())
    try await first.transition(id("entry:1"), to: .inFlight, error: nil)
    try await first.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: scope)
    let snapshot = try await reopened.snapshot()
    #expect(snapshot.outbox.count == 1)
    #expect(snapshot.outbox[0].requestBytes == item.requestBytes)
    #expect(snapshot.outbox[0].request == request)
    #expect(snapshot.outbox[0].state == .pending)
    #expect(snapshot.outbox[0].attempts == 1)
    let entity = try #require(snapshot.entity(id("local:task")))
    #expect(entity.confirmed == nil)
    if case let .task(content) = entity.visibleContent { #expect(content.title == "Café 🧭\nkept") }
    else { Issue.record("Expected task draft") }
    try await reopened.transition(id("entry:1"), to: .conflict, error: .object(["code": .string("revision_conflict")]))
    try await reopened.close()
    let third = try SQLiteRepository(databaseURL: url, binding: scope)
    let conflict = try await third.snapshot()
    #expect(conflict.outbox[0].state == .conflict)
    #expect(conflict.outbox[0].requestBytes == item.requestBytes)
    await expect(.pendingMutationRequiresReconciliation) { try await third.transition(id("entry:1"), to: .pending, error: nil) }
    try await third.close()
}

@Test func openingDifferentAccountOrWorkspaceCannotReuseCache() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), original = try binding()
    let first = try SQLiteRepository(databaseURL: url, binding: original)
    _ = try await first.stage(create("task:1", mutation: "m:1"), entryId: id("e:1"), createdAt: instant())
    try await first.close()
    await expect(.bindingMismatch) { _ = try SQLiteRepository(databaseURL: url, binding: binding("workspace-other")) }
    await expect(.bindingMismatch) { _ = try SQLiteRepository(databaseURL: url, binding: binding(subject: UUID())) }
    let valid = try SQLiteRepository(databaseURL: url, binding: original)
    #expect(try await valid.snapshot().outbox.count == 1)
    try await valid.close()
}

@Test(arguments: [false, true]) func invalidReferencesAndIdempotencyAreAtomic(sqlite: Bool) async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let repository: any TaskRepository = sqlite
        ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: binding())
        : InMemoryRepository(binding: try binding())
    let bad = try MutationRequest(mutationId: id("m:bad"), workspaceId: id("workspace-demo"), entityId: id("task:bad"), action: "create_task", expectedRevision: 0, data: ["title": .string("Invalid association"), "projectId": .string("missing-project")])
    await expect(.missingReference) { _ = try await repository.stage(bad, entryId: id("e:bad"), createdAt: instant()) }
    let empty = try await repository.snapshot(); #expect(empty.entities.isEmpty && empty.outbox.isEmpty)
    let request = try create("task:1", mutation: "m:1")
    let first = try await repository.stage(request, entryId: id("e:1"), createdAt: instant())
    let before = try await repository.snapshot()
    let retry = try await repository.stage(request, entryId: id("new-client-entry"), createdAt: instant())
    #expect(retry == first)
    #expect(try await repository.snapshot() == before)
    await expect(.payloadMismatch) { _ = try await repository.stage(create("task:1", mutation: "m:1", title: "Changed payload"), entryId: id("e:2"), createdAt: instant()) }
    #expect(try await repository.snapshot() == before)
    if let sqlite = repository as? SQLiteRepository { try await sqlite.close() }
}

@Test func failedSQLiteCommitRollsBackEntityIdentityAndOutboxTogether() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite")
    let repository = try SQLiteRepository(databaseURL: url, binding: binding())
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { db in try db.execute(sql: "CREATE TRIGGER fail_outbox BEFORE INSERT ON next_outbox BEGIN SELECT RAISE(ABORT, 'synthetic transaction failure'); END") }
    do { _ = try await repository.stage(create("task:tx", mutation: "m:tx"), entryId: id("e:tx"), createdAt: instant()); Issue.record("Expected injected SQLite failure") }
    catch is DatabaseError {}
    let after = try await repository.snapshot(); #expect(after.entities.isEmpty && after.outbox.isEmpty)
    let ids = try await inspector.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM next_identity") }; #expect(ids == 0)
    try await inspector.write { try $0.execute(sql: "DROP TRIGGER fail_outbox") }
    _ = try await repository.stage(create("task:tx", mutation: "m:tx"), entryId: id("e:tx"), createdAt: instant())
    #expect(try await repository.snapshot().outbox.count == 1)
    try await repository.close(); try inspector.close()
}

@Test func twoStoreInstancesDoNotLoseIndependentWrites() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite")
    let a = try SQLiteRepository(databaseURL: url, binding: binding()), b = try SQLiteRepository(databaseURL: url, binding: binding())
    async let first = a.stage(create("task:a", mutation: "m:a"), entryId: id("e:a"), createdAt: instant())
    async let second = b.stage(create("task:b", mutation: "m:b"), entryId: id("e:b"), createdAt: instant())
    _ = try await (first, second)
    let snapshot = try await a.snapshot(); #expect(snapshot.entities.count == 2 && snapshot.outbox.count == 2)
    try await a.close(); try await b.close()
}
