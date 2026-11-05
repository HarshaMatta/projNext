import Foundation
import Testing
import NextDomain
import NextStorage

struct CanonicalCase: Decodable {
    let id: String
    let schema: String
    let value: JSONObject
}
func storageFixture(_ name: String, extension ext: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
}
func canonicalValue(_ name: String, changes: JSONObject = [:]) throws -> JSONObject {
    let cases = try JSONDecoder().decode([CanonicalCase].self, from: Data(contentsOf: storageFixture("canonical-records", extension: "json")))
    return try #require(cases.first { $0.id == name }).value.merging(changes) { _, new in new }
}
func canonical<T: Decodable>(_ type: T.Type, _ name: String, changes: JSONObject = [:]) throws -> T {
    try JSONDecoder().decode(type, from: JSONEncoder().encode(canonicalValue(name, changes: changes)))
}
func testBinding() throws -> WorkspaceBinding {
    WorkspaceBinding(subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, workspaceId: try DomainID("workspace-demo"))
}
func tempStorageDirectory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("NextStorageV2-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}
func canonicalSeed() throws -> [DomainRecord] {
    [.project(try canonical(ProjectRecord.self, "project-notes")),
     .task(try canonical(TaskRecord.self, "task-field-mapping")),
     .task(try canonical(TaskRecord.self, "unlinked-legacy-recurrence", changes: ["id": .string("task-legacy"), "status": .string("completed")])),
     .session(try canonical(WorkSessionRecord.self, "session-separate-from-due")),
     .session(try canonical(WorkSessionRecord.self, "legacy-zone-unresolved", changes: ["id": .string("session-unresolved")]))]
}

@Test func frozenCanonicalExamplesRoundTripWithoutSemanticLoss() throws {
    let cases = try JSONDecoder().decode([CanonicalCase].self, from: Data(contentsOf: storageFixture("canonical-records", extension: "json")))
    for example in cases {
        let source = try JSONEncoder().encode(example.value)
        let encoded: Data
        switch example.schema {
        case "Task": encoded = try JSONEncoder().encode(JSONDecoder().decode(TaskRecord.self, from: source))
        case "Project": encoded = try JSONEncoder().encode(JSONDecoder().decode(ProjectRecord.self, from: source))
        case "WorkSession": encoded = try JSONEncoder().encode(JSONDecoder().decode(WorkSessionRecord.self, from: source))
        default: Issue.record("Unexpected canonical schema"); continue
        }
        #expect(try JSONDecoder().decode(JSONObject.self, from: encoded) == example.value)
    }
    let historical = try canonical(TaskRecord.self, "unlinked-legacy-recurrence", changes: ["status": .string("completed")])
    #expect(historical.content.status == .completed && historical.content.completedAt == nil)
    #expect(historical.content.recurrence == .legacyUnlinked(frequency: .daily, anchor: .scheduled, timeZoneId: nil))
}

@Test(arguments: [false, true]) func canonicalIngestionRevisionsAndConflictPreserveDraft(sqlite: Bool) async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let repository: any TaskRepository = sqlite
        ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: testBinding())
        : InMemoryRepository(binding: try testBinding())
    let records = try canonicalSeed()
    try await repository.cacheConfirmed(records)
    let first = try await repository.snapshot()
    #expect(first.entities.count == 5 && first.outbox.isEmpty)
    try await repository.cacheConfirmed(records)
    #expect(try await repository.snapshot() == first)
    let request = try MutationRequest(mutationId: DomainID("revision-test"), workspaceId: testBinding().workspaceId,
        entityId: DomainID("task-demo-1"), action: "update_task", expectedRevision: 7,
        data: ["title": .string("Local draft survives")])
    let queued = try await repository.stage(request, entryId: DomainID("revision-entry"), createdAt: Instant("2026-11-04T20:00:00Z"))
    let staged = try await repository.snapshot()
    try await repository.cacheConfirmed([.task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["revision": .integer(6), "title": .string("Stale")]))])
    #expect(try await repository.snapshot() == staged)
    try await repository.cacheConfirmed([.task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["revision": .integer(8), "title": .string("Authoritative change")]))])
    let updated = try await repository.snapshot(), task = try #require(updated.entity(DomainID("task-demo-1")))
    #expect(task.confirmedRevision == 8 && task.localVersion == 3)
    if case let .task(content) = task.visibleContent { #expect(content.title == "Local draft survives") }
    else { Issue.record("Missing task draft") }
    if case let .task(record) = task.confirmed { #expect(record.content.title == "Authoritative change") }
    else { Issue.record("Missing confirmed task") }
    #expect(updated.outbox[0].requestBytes == queued.requestBytes)
    #expect(updated.outbox[0].request == queued.request)
    #expect(updated.outbox[0].state == .conflict)
    #expect(updated.taskProjections.first { $0.id == task.id }?.pendingState == .conflict)
    do {
        try await repository.cacheConfirmed([
            .project(try canonical(ProjectRecord.self, "project-notes", changes: ["revision": .integer(2)])),
            .task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["revision": .integer(8), "title": .string("Contradictory same revision")]))])
        Issue.record("Expected inconsistent revision")
    } catch let error as RepositoryError { #expect(error == .inconsistentRevision) }
    #expect(try await repository.snapshot() == updated)
    if let disk = repository as? SQLiteRepository { try await disk.close() }
}

@Test func projectionsHaveMemoryDiskParityAndSeparateDeadlinesFromIntervals() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let disk = try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: testBinding())
    let memory = InMemoryRepository(binding: try testBinding())
    var records = try canonicalSeed()
    records.append(.task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["id": .string("task-first"), "sortKey": .string("a0"), "due": .null])))
    records.append(.task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["id": .string("task-deleted"), "deletedAt": .string("2026-11-04T20:00:00Z")])))
    records.append(.session(try canonical(WorkSessionRecord.self, "session-separate-from-due", changes: ["id": .string("session-deleted"), "deletedAt": .string("2026-11-04T20:00:00Z")])))
    for repository in [memory as any TaskRepository, disk as any TaskRepository] {
        try await repository.cacheConfirmed(records.reversed())
        let before = try await repository.snapshot()
        #expect(before.taskProjections.map(\.id.rawValue) == ["task-first", "task-demo-1", "task-legacy"])
        #expect(before.scheduleProjection.deadlines.map(\.taskId.rawValue) == ["task-demo-1", "task-legacy"])
        #expect(before.scheduleProjection.sessions.map(\.id.rawValue) == ["session-demo", "session-unresolved"])
        let unresolved = try #require(before.scheduleProjection.sessions.last)
        #expect(unresolved.timing == .legacyLocalUnresolved(localDate: try DateOnly("2026-11-04"), startMinute: 540, endMinute: 630, timeZoneId: nil))
        let request = try MutationRequest(mutationId: DomainID("move-session"), workspaceId: testBinding().workspaceId,
            entityId: DomainID("session-demo"), action: "update_session", expectedRevision: 1,
            data: ["timing": .object(["kind": .string("resolved"), "startAt": .string("2026-11-05T16:00:00Z"),
                "endAt": .string("2026-11-05T17:00:00Z"), "timeZoneId": .string("America/New_York")])])
        _ = try await repository.stage(request, entryId: DomainID("move-entry"), createdAt: Instant("2026-11-04T20:00:00Z"))
        let after = try await repository.snapshot()
        #expect(after.scheduleProjection.deadlines.map(\.due) == before.scheduleProjection.deadlines.map(\.due))
        #expect(after.scheduleProjection.sessions.map(\.id) == before.scheduleProjection.sessions.map(\.id))
        #expect(after.scheduleProjection.sessions[0].timing != before.scheduleProjection.sessions[0].timing)
        #expect(after.scheduleProjection.sessions[0].pendingState == .pending)
        #expect(after.taskProjections.first { $0.id.rawValue == "task-demo-1" }?.pendingState == .pending)
        let competing = try MutationRequest(mutationId: DomainID("competing"), workspaceId: testBinding().workspaceId,
            entityId: DomainID("task-demo-1"), action: "update_task", expectedRevision: 7, data: ["title": .string("Blocked")])
        do { _ = try await repository.stage(competing, entryId: DomainID("competing-entry"), createdAt: Instant("2026-11-04T20:00:00Z")); Issue.record("Expected aggregate guard") }
        catch let error as RepositoryError { #expect(error == .pendingMutationRequiresReconciliation) }
        #expect(try await repository.snapshot() == after)
    }
    let memorySnapshot = await memory.snapshot(), diskSnapshot = try await disk.snapshot()
    #expect(memorySnapshot == diskSnapshot)
    #expect(memorySnapshot.taskProjections == diskSnapshot.taskProjections)
    #expect(memorySnapshot.scheduleProjection == diskSnapshot.scheduleProjection)
    try await disk.close()
    let reopened = try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: testBinding())
    #expect(try await reopened.snapshot().scheduleProjection == memorySnapshot.scheduleProjection)
    try await reopened.close()
}
