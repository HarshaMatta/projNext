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

    // Start two empty caches, capture with the network unused, then alternate writers.
    let capturedID = try DomainID("from-offline-inbox")
    var phone = try open("capture.sqlite")
    let mac = try open("edit.sqlite")
    func stage(on client: SQLiteRepository, action: String, revision: Int64, fields: JSONObject? = nil) async throws {
        let id = try DomainID("lifecycle-" + String(revision))
        let command = try MutationRequest(mutationId: id, workspaceId: workspace, entityId: capturedID,
                                          action: action, expectedRevision: revision, data: fields)
        _ = try await client.stage(command, entryId: id, createdAt: now)
    }
    func record(on client: SQLiteRepository) async throws -> TaskRecord {
        guard case let .task(value)? = try await client.snapshot().entity(capturedID)?.confirmed else {
            throw SyncError.invalidPayload("Missing canonical capture")
        }
        return value
    }
    try await stage(on: phone, action: "create_task", revision: 0,
                    fields: ["title": .string("Offline capture"), "descriptionMarkdown": .string(""), "projectId": .null])
    let bytes = try #require(try await phone.snapshot().outbox.first?.requestBytes)
    try await phone.close()
    phone = try open("capture.sqlite")
    #expect(try await phone.snapshot().outbox.first?.requestBytes == bytes)
    for revision: Int64 in 1...4 {
        let writer = revision.isMultiple(of: 2) ? mac : phone
        let reader = revision.isMultiple(of: 2) ? phone : mac
        switch revision {
        case 2: try await stage(on: writer, action: "update_task", revision: 1, fields: ["title": .string("Mac edit")])
        case 3: try await stage(on: writer, action: "complete_task", revision: 2)
        case 4: try await stage(on: writer, action: "reopen_task", revision: 3)
        default: break
        }
        _ = try await engine(writer).syncCycle()
        _ = try await engine(reader).syncCycle()
        let confirmed = try await record(on: writer)
        #expect(confirmed == (try await record(on: reader)))
        #expect(confirmed.metadata.revision == revision)
        #expect(confirmed.content.title == (revision == 1 ? "Offline capture" : "Mac edit"))
        #expect(confirmed.content.status == (revision == 3 ? .completed : .open))
        #expect(try await writer.snapshot().outbox.isEmpty)
    }
    let offline = try MutationRequest(mutationId: DomainID("offline-conflict"), workspaceId: workspace,
        entityId: capturedID, action: "update_task", expectedRevision: 4, data: ["title": .string("Phone draft")])
    let localEntry = try DomainID("local-conflict")
    _ = try await phone.stage(offline, entryId: localEntry, createdAt: now)
    try await stage(on: mac, action: "update_task", revision: 4, fields: ["title": .string("Second Mac edit")])
    _ = try await engine(mac).syncCycle()
    _ = try await engine(phone).syncCycle()
    let review = try await phone.snapshot()
    #expect(review.outbox.first?.state == .conflict)
    #expect(review.entity(capturedID)?.confirmedRevision == 5)
    guard case let .task(draft)? = review.entity(capturedID)?.draft else { throw RepositoryError.missingReference }
    #expect(draft.title == "Phone draft")
    #expect(try await record(on: phone).content.title == "Second Mac edit")
    try await phone.resolveConflict(entryId: localEntry, reviewedRevision: 5,
        decision: .reapply(mutationId: DomainID("reviewed-reapply"), entryId: DomainID("reviewed-entry"), createdAt: now))
    _ = try await engine(phone).syncCycle()
    _ = try await engine(mac).syncCycle()
    let resolved = try await record(on: phone)
    #expect(resolved == (try await record(on: mac)))
    #expect(resolved.metadata.revision == 6 && resolved.content.title == "Phone draft")
    func ownerEngine(_ client: SQLiteRepository) -> SyncEngine {
        SyncEngine(repository: client, transport: transport, tokenProvider: { token }, workspaceId: workspace, syncOwnerReviews: true)
    }
    _ = try await ownerEngine(phone).syncCycle()
    let reviews = try await phone.snapshot().proposals
    let firstReview = try #require(reviews.first { $0.planId.rawValue == "native-plan-first" })
    let otherReview = try #require(reviews.first { $0.planId.rawValue == "native-plan-second" })
    #expect(firstReview.targetEntityIds == otherReview.targetEntityIds && firstReview.id != otherReview.id)
    let target = try DomainID("task-a")
    let originalTitle = try await phone.snapshot().entity(target)?.confirmed
    try await phone.queueProposalDecision(reviewed: firstReview, decision: .accept, mutationId: DomainID("approve-first"))
    try await phone.close()
    phone = try open("capture.sqlite")
    #expect(try await phone.snapshot().pendingProposalDecisions[firstReview.id] == .accept)
    #expect(try await phone.snapshot().entity(target)?.confirmed == originalTitle)
    await #expect(throws: SyncError.self) { try await ownerEngine(phone).syncCycle() }
    try await phone.close()
    phone = try open("capture.sqlite")
    #expect(try await phone.snapshot().proposals.first { $0.id == firstReview.id }?.status == .pending)
    _ = try await ownerEngine(phone).syncCycle()
    let accepted = try await phone.snapshot()
    #expect(accepted.pendingProposalDecisions.isEmpty)
    #expect(accepted.proposals.first { $0.id == firstReview.id }?.status == .accepted)
    #expect(accepted.proposals.first { $0.id == otherReview.id }?.status == .pending)
    try await phone.queueProposalDecision(reviewed: otherReview, decision: .accept, mutationId: DomainID("stale-second"))
    _ = try await ownerEngine(phone).syncCycle()
    #expect(try await phone.snapshot().refusedProposalDecisions[otherReview.id] != nil)
    #expect(try await phone.snapshot().entity(target)?.confirmedRevision == 3)
    try await phone.discardRefusedDecision(otherReview.id)
    try await phone.queueProposalDecision(reviewed: otherReview, decision: .reject, mutationId: DomainID("reject-second"))
    _ = try await ownerEngine(phone).syncCycle()
    _ = try await ownerEngine(mac).syncCycle()
    for client in [phone, mac] {
        let snapshot = try await client.snapshot()
        #expect(snapshot.proposals.first { $0.id == otherReview.id }?.status == .rejected)
        guard case let .task(record)? = snapshot.entity(target)?.confirmed else { throw RepositoryError.missingReference }
        #expect(record.content.title == "Reviewed first" && record.metadata.revision == 3)
    }
    try await stage(on: phone, action: "delete_task", revision: 6)
    _ = try await ownerEngine(phone).syncCycle()
    _ = try await ownerEngine(mac).syncCycle()
    for client in [phone, mac] {
        let deleted = try await record(on: client)
        #expect(deleted.metadata.revision == 7 && deleted.metadata.deletedAt != nil)
        #expect(try await client.snapshot().outbox.isEmpty)
    }
    try await phone.close()
    try await mac.close()
}
