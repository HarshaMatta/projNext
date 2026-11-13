import Foundation
import NextDomain
@testable import NextStorage
import Testing

@Test(.enabled(if: ProcessInfo.processInfo.environment["NEXT_NATIVE_REPLAY_URL"] != nil))
func interruptedTitleWithPostgres() async throws {
    let environment = ProcessInfo.processInfo.environment
    let url = try #require(environment["NEXT_NATIVE_REPLAY_URL"].flatMap(URL.init(string:)))
    let token = try #require(environment["NEXT_NATIVE_REPLAY_TOKEN"])
    let transport = URLSessionSyncTransport(baseURL: url)
    let directory = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let workspace = try DomainID("workspace-a")
    let task = try DomainID("task-inbox")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
    func open(_ file: String) throws -> SQLiteRepository {
        try SQLiteRepository(databaseURL: directory.appendingPathComponent(file), binding: binding)
    }
    func engine(_ repository: SQLiteRepository) -> SyncEngine {
        SyncEngine(repository: repository, transport: transport, tokenProvider: { token }, workspaceId: workspace)
    }
    func edit(_ title: String, _ revision: Int64, _ id: String) throws -> MutationRequest {
        try MutationRequest(mutationId: DomainID(id), workspaceId: workspace, entityId: task,
                            action: "update_task", expectedRevision: revision, data: ["title": .string(title)])
    }
    func confirmed(_ repository: SQLiteRepository) async throws -> TaskRecord {
        let state = try await repository.snapshot()
        guard case let .task(record)? = state.entity(task)?.confirmed else {
            throw SyncError.invalidPayload("Missing confirmed Inbox task")
        }
        return record
    }
    let now = try Instant("2026-11-13T12:00:00Z")
    var first = try open("first.sqlite")
    let second = try open("second.sqlite")
    _ = try await engine(first).pullChanges()
    _ = try await engine(second).pullChanges()
    #expect(try await confirmed(first).content.title == "A")
    let originalCursor = try #require(try await first.fetchSyncState().cursor)
    let command = try edit("B", 1, "edit-a-to-b")
    let staged = try await first.stage(command, entryId: DomainID("entry"), createdAt: now)

    try await first.close()
    first = try open("first.sqlite")
    let pending = try #require(try await first.snapshot().outbox.first)
    #expect(pending.requestBytes == staged.requestBytes && pending.request.mutationId == command.mutationId)
    #expect(pending.state == .pending)
    guard case let .task(draft)? = try await first.snapshot().entity(task)?.visibleContent else {
        throw SyncError.invalidPayload("Missing pending title")
    }
    #expect(draft.title == "B")

    // The loopback server commits the first request and drops the successful reply.
    await #expect(throws: SyncError.self) { try await engine(first).drainOutbox() }
    try await first.close()
    first = try open("first.sqlite")
    #expect(try await first.snapshot().outbox.first?.requestBytes == staged.requestBytes)
    let result = try await engine(first).drainOutbox()
    #expect(result.pushedCount == 1)
    try await first.close()
    first = try open("first.sqlite")
    let committed = try await confirmed(first)
    #expect(committed.content.title == "B" && committed.metadata.revision == 2)
    #expect(try await first.snapshot().outbox.isEmpty)

    // Reopen between applying the actual server page and advancing its cursor.
    enum Interruption: Error { case beforeCursor }
    do {
        _ = try await engine(first).pullChanges { throw Interruption.beforeCursor }
        Issue.record("Expected interruption before cursor persistence")
    } catch Interruption.beforeCursor {}
    try await first.close()
    first = try open("first.sqlite")
    #expect(try await first.fetchSyncState().cursor == originalCursor)
    for (index, client) in [first, second].enumerated() {
        let cursor = try await client.fetchSyncState().cursor
        _ = try await engine(client).pullChanges()
        #expect(try await client.fetchSyncState().cursor != cursor)
        #expect(try await confirmed(client) == committed)
        _ = try await client.stage(edit("C", 2, "next-\(index)"), entryId: DomainID("next"), createdAt: now)
        try await client.close()
    }
}
