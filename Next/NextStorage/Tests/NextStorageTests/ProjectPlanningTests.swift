import Foundation
import Testing
import NextDomain
import NextStorage

@Test func historicalCompletionCreditAndReopening() throws {
    let old = TaskContent(title: "Tracks", status: .completed, estimateSeconds: 2_700)
    let map = TaskContent(title: "Map", estimateSeconds: 5_400)
    let historical = old.ticketPlanning
    #expect(historical.creditBasis == .historical)
    #expect(historical.earnedSeconds == 2_700)
    #expect(map.ticketPlanning.earnedSeconds == 0)

    let inProgress = try TicketPlanning(state: .inProgress, remainingSeconds: 3_600, creditSeconds: nil, creditBasis: .none)
    let done = try inProgress.transitioning(to: .completed, estimate: map.estimateSeconds)
    #expect(done.earnedSeconds == 5_400)
    #expect(done.outstandingSeconds == 0)
    #expect([historical, done].compactMap(\.earnedSeconds).reduce(0, +) == 8_100)

    let corrected = try done.correctedCredit(4_500)
    let reopened = try corrected.transitioning(to: .todo, estimate: 20)
    #expect(reopened.remainingSeconds == 3_600)
    #expect(reopened.earnedSeconds == 0)
    #expect(reopened.creditBasis == .manual)
    let recompleted = try reopened.transitioning(to: .completed, estimate: 20)
    #expect(recompleted == corrected)
    #expect([historical, recompleted].compactMap(\.earnedSeconds).reduce(0, +) == 7_200)
    #expect(try corrected.correctedCredit(0).earnedSeconds == 0)
    #expect(throws: RepositoryError.self) { try reopened.correctedCredit(200) }

    let unknown = TaskContent(title: "Historical undetermined work", status: .completed)
    #expect(unknown.ticketPlanning.creditBasis == .unknown)
    #expect(unknown.ticketPlanning.earnedSeconds == nil)
    let openUnknown = try unknown.ticketPlanning.transitioning(to: .todo, estimate: nil)
    #expect(try openUnknown.transitioning(to: .completed, estimate: 900).earnedSeconds == nil)
}

@Test func projectPlanningVersionAndLocalDraftSurviveRelaunch() async throws {
    let directory = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "planning.sqlite")
    let workspace = try DomainID("plan-workspace")
    let project = try DomainID("plan-project")
    let ticket = try DomainID("plan-ticket")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
    let now = try Instant("2026-12-14T13:00:00Z")
    func metadata(_ id: DomainID) -> RecordMetadata {
        RecordMetadata(id: id, workspaceId: workspace, revision: 1, createdAt: now, updatedAt: now)
    }
    let legacy = TaskRecord(metadata: metadata(ticket), content: TaskContent(title: "Map", projectId: project, estimateSeconds: 5_400))
    let legacyWire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(legacy))
    #expect(legacyWire["planning"] == nil)
    #expect(try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(legacy)) == legacy)

    let start = try DateOnly("2026-12-14"), target = try DateOnly("2026-12-16")
    let dates = try ProjectDates(start: nil, target: target)
    #expect(throws: RepositoryError.self) { try ProjectDates(start: target, target: start) }
    let active = try TicketPlanning(state: .inProgress, remainingSeconds: 3_600, creditSeconds: nil, creditBasis: .none)
    var wire = legacyWire
    wire["planning"] = .object(active.json)
    let upgraded = try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(wire))
    #expect(upgraded.content.planning == active)
    var unknownVersion = active.json
    unknownVersion["version"] = .integer(2)
    wire["planning"] = .object(unknownVersion)
    #expect(throws: RepositoryError.self) { try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(wire)) }

    let repository = try SQLiteRepository(databaseURL: url, binding: binding)
    try await repository.cacheConfirmed([.task(upgraded), .project(ProjectRecord(metadata: metadata(project), content: ProjectContent(title: "Research", notesMarkdown: "Preserve these notes")))])
    let patch = try MutationRequest(mutationId: DomainID("date-patch"), workspaceId: workspace, entityId: project, action: "update_project",
                                    expectedRevision: 1, data: ["planning": .object(dates.json)])
    let staged = try await repository.stage(patch, entryId: DomainID("date-outbox"), createdAt: now)
    try await repository.close()

    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    let snapshot = try await reopened.snapshot()
    #expect(snapshot.outbox.first?.requestBytes == staged.requestBytes)
    let saved = try #require(snapshot.entities.first { $0.id == project })
    guard case let .project(content) = saved.visibleContent else { Issue.record("Missing project"); return }
    #expect(content.planning == dates)
    #expect(content.notesMarkdown == "Preserve these notes")
    try await reopened.close()
}
