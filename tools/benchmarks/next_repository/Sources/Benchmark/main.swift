import CryptoKit
import Foundation
import NextStorage
import NextDomain

let arguments = CommandLine.arguments
let tasks = Int(arguments.dropFirst().first ?? "300") ?? 0
let sessions = Int(arguments.dropFirst(2).first ?? "150") ?? 0
let repetitions = Int(arguments.dropFirst(3).first ?? "7") ?? 0
guard repetitions > 0, repetitions <= 100,
      tasks >= repetitions * 5 + 10, sessions >= repetitions * 4 else {
    throw BenchmarkInputError.invalidFixture
}
enum BenchmarkInputError: LocalizedError {
    case invalidFixture
    var errorDescription: String? {
        "Usage: Benchmark [taskCount] [sessionCount] [repetitions]. Use 1–100 repetitions, at least 5 × repetitions + 10 tasks and 4 × repetitions sessions."
    }
}
let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("next-perf-" + UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let url = root.appendingPathComponent("workspace.sqlite")
func id(_ text: String) throws -> DomainID { try DomainID(text) }
let workspace = try id("benchmark")
let binding = WorkspaceBinding(subject: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, workspaceId: workspace)
let now = try Instant("2026-12-16T12:00:00Z")
func metadata(_ key: DomainID, _ revision: Int64 = 1) -> RecordMetadata {
    RecordMetadata(id: key, workspaceId: workspace, revision: revision, createdAt: now, updatedAt: now)
}
let projects = try (0..<20).map { try id("project-\($0)") }
let tickets = try (0..<tasks).map { try id("ticket-\($0)") }
let bookings = try (0..<sessions).map { try id("session-\($0)") }
let timing = SessionTiming.resolved(startAt: now, endAt: Instant(date: now.date.addingTimeInterval(1800)), timeZoneId: "UTC")
let futureTiming = SessionTiming.resolved(startAt: Instant(date: now.date.addingTimeInterval(3600)),
    endAt: Instant(date: now.date.addingTimeInterval(5400)), timeZoneId: "UTC")
func ticket(_ i: Int, revision: Int64 = 1) -> DomainRecord {
    .task(TaskRecord(metadata: metadata(tickets[i], revision),
        content: TaskContent(title: "Sample ticket \(i) planning", descriptionMarkdown: String(repeating: "example ", count: 32),
            projectId: projects[i % projects.count], estimateSeconds: i.isMultiple(of: 3) ? 3600 : 1800)))
}
let records: [DomainRecord] =
    projects.enumerated().map { .project(ProjectRecord(metadata: metadata($0.element), content: ProjectContent(title: "Project \($0.offset)"))) }
    + tickets.indices.map { ticket($0) }
    + bookings.enumerated().map {
         let start = Instant(date: now.date.addingTimeInterval(Double($0.offset) * 3600))
         let end = Instant(date: start.date.addingTimeInterval(1800))
         return .session(WorkSessionRecord(metadata: metadata($0.element),
            content: SessionContent(taskId: tickets[$0.offset % tickets.count],
              timing: .resolved(startAt: start, endAt: end, timeZoneId: "UTC"))))
       }
var measurements: [String: [Double]] = [:]
@MainActor func measure<T>(_ name: String, _ action: @MainActor () async throws -> T) async rethrows -> T {
    let start = ContinuousClock.now
    let result = try await action()
    let elapsed = start.duration(to: .now).components
    measurements[name, default: []].append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
    return result
}
func request(_ key: String, entity: DomainID, action: String, revision: Int64, data: JSONObject? = nil) throws -> MutationRequest {
    try MutationRequest(mutationId: id("m-" + key), workspaceId: workspace, entityId: entity, action: action,
        expectedRevision: revision, data: data)
}
var repo = try SQLiteRepository(databaseURL: url, binding: binding)
try await repo.seedIfEmpty(records)
for index in 0..<repetitions {
    try await repo.close()
    repo = try await measure("reopen_sqlite") { try SQLiteRepository(databaseURL: url, binding: binding) }
    let snapshot = try await measure("workspace_snapshot") { try await repo.snapshot() }
    precondition(snapshot.entities.count >= records.count)
    let projected = await measure("workspace_projection") { snapshot.taskAndScheduleProjections() }
    let project = snapshot.projectProjections[0]
    let work = await measure("project_projection") {
        ProjectWorkProjection(project: project, tasks: projected.tasks, sessions: projected.schedule.sessions,
            now: now.date, zone: .gmt)
    }
    precondition(!work.tickets.isEmpty)
    let query = "ticket 1"
    let names = Dictionary(uniqueKeysWithValues: snapshot.projectProjections.map { ($0.id, $0.content.title) })
    let matches = await measure("search_projected") {
        projected.tasks.filter {
            $0.content.matchesSearch(query, projectTitle: $0.content.projectId.flatMap { names[$0] } ?? "Inbox")
        }.count
    }
    precondition(matches > 0)
    let dates = try ["2026-12-16", "2026-12-17", "2026-12-18"].map(DateOnly.init)
    let proposals = try await measure("make_time_solver") {
        try SchedulingConstraintSolverV2.proposeSchedule(tasks: projected.tasks, existingSessions: projected.schedule.sessions,
            targetDates: dates, maximumTasks: 20, notBefore: now.date)
    }
    print("sample \(index + 1) placements=\(proposals.count)")
    let create = try request("c-\(index)", entity: id("new-\(index)"), action: "create_task", revision: 0, data: ["title": .string("New ticket")])
    let edit = try request("e-\(index)", entity: tickets[index], action: "update_task", revision: 1, data: ["title": .string("Updated ticket")])
    let complete = try request("d-\(index)", entity: tickets[repetitions+index], action: "complete_task", revision: 1)
    let createEntry = try id("create-entry-\(index)")
    _ = try await measure("stage_create_ticket") { try await repo.stage(create, entryId: createEntry, createdAt: now) }
    _ = try await measure("stage_edit_ticket") { try await repo.stage(edit, entryId: id("edit-entry-\(index)"), createdAt: now) }
    _ = try await measure("stage_complete_ticket") { try await repo.stage(complete, entryId: id("complete-entry-\(index)"), createdAt: now) }
    _ = try await measure("stage_create_session") { try await repo.createSession(taskId: tickets[2*repetitions+index], timing: timing,
        sessionId: id("new-session-\(index)"), entryId: id("new-session-entry-\(index)"), createdAt: now) }
    _ = try await measure("stage_reschedule_session") { try await repo.updateSession(sessionId: bookings[3*repetitions+index],
        timing: futureTiming, entryId: id("session-edit-entry-\(index)"), createdAt: now) }
    try await measure("sync_mark_inflight") { try await repo.transition(createEntry, to: .inFlight, error: nil) }
    let canonical = DomainRecord.task(TaskRecord(metadata: metadata(create.entityId), content: TaskContent(title: "New ticket")))
    let receipt = try MutationReceipt(receiptId: id("receipt-\(index)"), mutationId: create.mutationId, entityId: create.entityId,
        action: .createTask, beforeRevision: 0, afterRevision: 1, sequence: Int64(index+1))
    try await measure("sync_ack_receipt") { try await repo.acknowledgeCanonicalReceipt(entryId: createEntry, receipt: receipt, records: [canonical]) }
    try await measure("sync_apply_ten_changes") {
        let updated = (0..<10).map { ticket(5*repetitions + $0, revision: Int64(index+2)) }
        try await repo.applyChangesPage(records: updated, cursor: "cursor-\(index)", acquiredAt: now)
    }
    _ = try await measure("sync_read_cursor") { try await repo.fetchSyncState() }
    try await measure("sync_save_cursor") { try await repo.saveSyncCursor("cursor-saved-\(index)", acquiredAt: now) }
    try await measure("sync_record_attempt") { try await repo.recordSyncAttempt(at: now, success: index.isMultiple(of: 2)) }
}
print("tasks=\(tasks) sessions=\(sessions) projects=\(projects.count) repetitions=\(repetitions)")
for (name, samples) in measurements.sorted(by: { $0.key < $1.key }) {
    let sorted = samples.sorted()
    let middle = sorted.count / 2
    let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    let p95 = sorted[Int((Double(sorted.count) * 0.95).rounded(.up)) - 1]
    print("\(name): median \(String(format: "%.3f", median)) ms; p95 \(String(format: "%.3f", p95)) ms")
}

let finalSnapshot = try await repo.snapshot()
let cursor = try await repo.fetchSyncState()
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
var signature = SHA256()
signature.update(data: try encoder.encode(finalSnapshot.entities.sorted { $0.id < $1.id }))
signature.update(data: try encoder.encode(finalSnapshot.outbox.map(\.request)))
signature.update(data: try encoder.encode(cursor))
precondition(finalSnapshot.outbox.count == repetitions * 4)
precondition(finalSnapshot.entities.count == records.count + repetitions * 2)
print("entities=\(finalSnapshot.entities.count) pending=\(finalSnapshot.outbox.count) parity=\(signature.finalize())")
var wireSignature = SHA256()
wireSignature.update(data: try encoder.encode(finalSnapshot.outbox.map(\.requestBytes)))
wireSignature.update(data: try encoder.encode(finalSnapshot.syncCoverage.map(\.rawValue).sorted()))
print("pending bytes and coverage=\(wireSignature.finalize())")
try await repo.close()
