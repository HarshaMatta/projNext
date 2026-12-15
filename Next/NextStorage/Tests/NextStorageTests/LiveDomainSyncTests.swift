import Foundation
import Testing
import NextDomain
@testable import NextStorage

private final class SingleRecordDomainTransport: SyncTransport, @unchecked Sendable {
    let inner: URLSessionSyncTransport
    var requestedCoverage: Set<EntityKind>? { inner.requestedCoverage }
    init(_ url: URL, planning: Bool = false) {
        inner = URLSessionSyncTransport(baseURL: url, entityTypes: [.task, .project, .workSession], projectPlanning: planning)
    }
    func pushMutation(_ bytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> { try await inner.pushMutation(bytes, bearerToken: bearerToken) }
    func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError> {
        try await inner.fetchChanges(workspaceId: workspaceId, cursor: cursor, limit: 1, bearerToken: bearerToken)
    }
    func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError> {
        try await inner.fetchSnapshot(workspaceId: workspaceId, pageToken: pageToken, limit: 1, bearerToken: bearerToken)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NEXT_DOMAIN_SYNC_URL"] != nil))
func projectsAndSessionsConvergeWithPostgres() async throws {
    let env = ProcessInfo.processInfo.environment
    let url = try #require(env["NEXT_DOMAIN_SYNC_URL"].flatMap(URL.init(string:)))
    let token = try #require(env["NEXT_DOMAIN_SYNC_TOKEN"]), expired = try #require(env["NEXT_DOMAIN_SYNC_EXPIRED_CURSOR"])
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("workspace-a"))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    func open(_ name: String) throws -> SQLiteRepository { try SQLiteRepository(databaseURL: root.appendingPathComponent(name), binding: binding) }
    var a = try open("a.sqlite"); let b = try open("b.sqlite")
    let transport = SingleRecordDomainTransport(url)
    func engine(_ repo: SQLiteRepository) -> SyncEngine { SyncEngine(repository: repo, transport: transport, tokenProvider: { token }, workspaceId: binding.workspaceId) }
    let now = try Instant("2027-01-15T10:00:00Z")
    func stage(_ repo: SQLiteRepository, _ action: String, _ id: String, _ revision: Int64, _ data: JSONObject? = nil) async throws {
        let mutation = try DomainID("live-" + action + "-" + id + "-" + String(revision))
        _ = try await repo.stage(MutationRequest(mutationId: mutation, workspaceId: binding.workspaceId, entityId: DomainID(id), action: action, expectedRevision: revision, data: data), entryId: mutation, createdAt: now)
    }
    func timing(_ hour: Int, zone: String = "America/New_York") -> JSONObject {
        ["kind": .string("resolved"), "startAt": .string("2027-01-15T\(hour):00:00Z"), "endAt": .string("2027-01-15T\(hour):30:00Z"), "timeZoneId": .string(zone)]
    }
    func converge() async throws {
        _ = try await engine(a).pullChanges(); _ = try await engine(b).pullChanges()
        let first = try await a.snapshot(), second = try await b.snapshot()
        for id in ["live-project", "live-task", "live-one", "live-two"] {
            #expect(first.entity(try DomainID(id))?.confirmed == second.entity(try DomainID(id))?.confirmed)
        }
    }
    _ = try await engine(a).pullChanges(); _ = try await engine(b).pullChanges()
    // The loopback gateway refuses the first project create. All successful
    // writes go through the real authenticated mutation path.
    try await stage(a, "create_project", "offline-project", 0, ["title": .string("Research")])
    try await stage(a, "create_task", "offline-map", 0, ["title": .string("Map"), "projectId": .string("offline-project")])
    try await stage(a, "create_session", "offline-block", 0, ["taskId": .string("offline-map"), "timing": .object(timing(17))])
    try await stage(a, "create_task", "offline-errand", 0, ["title": .string("Errand")])
    let original = try await a.snapshot().outbox
    #expect(try await engine(a).drainOutbox().pushedCount == 1)
    try await a.close(); a = try open("a.sqlite")
    #expect(try await engine(a).drainOutbox().pushedCount == 0)
    let held = try await a.snapshot().outbox
    #expect(held.map(\.state) == [.permissionRequired, .pending, .pending])
    #expect(held.map(\.requestBytes) == original.prefix(3).map(\.requestBytes))
    _ = try await engine(b).pullChanges()
    let beforeRetry = try await b.snapshot()
    #expect(beforeRetry.entity(try DomainID("offline-errand"))?.confirmed != nil)
    for item in held { #expect(beforeRetry.entity(item.request.entityId) == nil) }
    let rejected = try #require(held.first)
    try await a.resolveConflict(entryId: rejected.clientEntryId, reviewedRevision: 0, decision: .retryProjectCreation)
    #expect(try await engine(a).drainOutbox().pushedCount == 3)
    #expect(try await engine(a).drainOutbox().pushedCount == 0)
    try await converge()
    let local = try await a.snapshot(), remote = try await b.snapshot()
    for item in original {
        let record = try #require(local.entity(item.request.entityId)?.confirmed)
        #expect(remote.entity(item.request.entityId)?.confirmed == record)
    }
    #expect(remote.scheduleProjection.sessions.filter { $0.taskId.rawValue == "offline-map" }.count == 1)

    try await stage(a, "create_project", "live-project", 0, ["title": .string("Native project")])
    #expect(try await engine(a).drainOutbox().pushedCount == 1); try await converge()
    try await stage(b, "update_project", "live-project", 1, ["title": .string("Edited 東京"), "notesMarkdown": .string("Retained")])
    #expect(try await engine(b).drainOutbox().pushedCount == 1); try await converge()
    try await stage(a, "create_task", "live-task", 0, ["title": .string("Two sessions"), "projectId": .string("live-project"), "due": .object(["kind": .string("date"), "date": .string("2027-02-01")])])
    #expect(try await engine(a).drainOutbox().pushedCount == 1); try await converge()
    for (id, hour) in [("live-one", 10), ("live-two", 11)] {
        try await stage(a, "create_session", id, 0, ["taskId": .string("live-task"), "timing": .object(timing(hour))])
    }
    let bytes = try await a.snapshot().outbox.map(\.requestBytes)
    // The local router deliberately loses one successful session reply after commit.
    await #expect(throws: SyncError.self) { try await engine(a).drainOutbox() }
    try await a.close(); a = try open("a.sqlite")
    #expect(try await a.snapshot().outbox.map(\.requestBytes) == bytes)
    #expect(try await engine(a).drainOutbox().pushedCount == 2); try await converge()
    for (id, hour) in [("live-one", 12), ("live-two", 13)] {
        try await stage(a, "update_session", id, 1, ["timing": .object(timing(hour, zone: "Asia/Tokyo"))])
    }
    #expect(try await engine(a).drainOutbox().pushedCount == 2); try await converge()
    try await stage(a, "update_session", "live-one", 2, ["timing": .object(timing(14))])
    try await stage(b, "update_session", "live-one", 2, ["timing": .object(timing(15))])
    #expect(try await engine(a).drainOutbox().pushedCount == 1)
    #expect(try await engine(b).drainOutbox().blockedReason != nil)
    _ = try await engine(b).pullChanges()
    let conflict = try #require(try await b.snapshot().outbox.first)
    #expect(conflict.state == .conflict)
    try await b.resolveConflict(entryId: conflict.clientEntryId, reviewedRevision: 3, decision: .discard)
    #expect(try await b.snapshot().outbox.isEmpty)
    try await converge()
    // A real expired signed cursor recovers the mixed graph without destroying an unrelated draft.
    try await stage(b, "update_task", "task-inbox", 1, ["title": .string("Unrelated offline edit")])
    let pending = try await b.snapshot().outbox
    try await b.saveSyncCursor(expired, acquiredAt: now)
    #expect(try await engine(b).pullChanges().snapshotRecovered)
    #expect(try await b.snapshot().outbox == pending)
    let state = try await b.snapshot()
    guard case let .task(task)? = state.entity(try DomainID("live-task"))?.confirmed else { throw SyncError.invalidPayload("Missing task") }
    #expect(task.content.due == .date(try DateOnly("2027-02-01")))
    #expect(state.scheduleProjection.sessions.filter { $0.taskId == task.metadata.id }.count == 2)
    for (id, revision) in [("live-one", Int64(3)), ("live-two", Int64(2))] { try await stage(a, "delete_session", id, revision) }
    #expect(try await engine(a).drainOutbox().pushedCount == 2); try await converge()
    try await stage(b, "create_session", "offline-session", 0, ["taskId": .string("live-task"), "timing": .object(timing(16))])
    let sessionBytes = try #require(try await b.snapshot().outbox.first { $0.request.action == .createSession }?.requestBytes)
    let revision = try #require(try await a.snapshot().entity(DomainID("live-task"))?.confirmedRevision)
    try await stage(a, "delete_task", "live-task", revision)
    #expect(try await engine(a).drainOutbox().pushedCount == 1); try await converge()
    let unavailable = try #require(try await b.snapshot().outbox.first { $0.hasUnavailableSessionTask })
    #expect(unavailable.requestBytes == sessionBytes)
    try await b.resolveConflict(entryId: unavailable.clientEntryId, reviewedRevision: 0, decision: .discard)
    #expect(try await b.snapshot().outbox == pending)
    let impact: JSONObject = ["projectId": .string("live-project"), "projectRevision": .integer(2), "taskIds": .array([]), "taskRevisions": .object([:]), "sessionIds": .array([])]
    try await stage(a, "delete_project", "live-project", 2, ["impactHash": .string(ImportEncoding.sha256(try ImportEncoding.canonical(impact))), "taskDisposition": .string("move_to_inbox")])
    #expect(try await engine(a).drainOutbox().pushedCount == 1); try await converge()
    #expect(try await a.snapshot().entity(DomainID("live-project"))?.isDeleted == true)

    let upgraded = SingleRecordDomainTransport(url, planning: true)
    func upgradedEngine(_ repo: SQLiteRepository) -> SyncEngine {
        SyncEngine(repository: repo, transport: upgraded, tokenProvider: { token }, workspaceId: binding.workspaceId)
    }
    #expect(try await upgradedEngine(a).pullChanges().snapshotRecovered)
    #expect(try await upgradedEngine(b).pullChanges().snapshotRecovered)
    #expect(try await b.snapshot().outbox == pending)
    let dates = try ProjectDates(start: DateOnly("2027-01-14"), target: DateOnly("2027-01-16"))
    try await stage(a, "update_project", "offline-project", 1, ["planning": .object(dates.json)])
    #expect(try await upgradedEngine(a).drainOutbox().pushedCount == 1)
    _ = try await upgradedEngine(b).pullChanges()
    let versioned = try #require(try await b.snapshot().entity(DomainID("offline-project")))
    guard case let .project(content) = versioned.visibleContent else { throw SyncError.invalidPayload("Missing project") }
    #expect(content.planning == dates)
    #expect(content.title == "Research")
    #expect(try await b.snapshot().outbox == pending)
}
