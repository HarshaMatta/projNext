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

private func projectedWork(tasks: [(String, Int64?, TaskStatus, DueValue?)],
                           sessions: [(String, String, String, String)],
                           now: String, target: String? = nil) throws -> ProjectWorkProjection {
    let workspace = try DomainID("research")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
    let project = try DomainID("project")
    let clock = try Instant(now)
    func metadata(_ id: String) throws -> RecordMetadata {
        try RecordMetadata(id: DomainID(id), workspaceId: workspace, revision: 1, createdAt: clock, updatedAt: clock)
    }
    let date = try target.map(DateOnly.init)
    let content = try ProjectContent(json: ["title": .string("Research"), "notesMarkdown": .string(""), "palette": .null,
                                           "planning": .object(ProjectDates(start: nil, target: date).json)])
    var repository = RepositoryState(binding: binding)
    let records: [DomainRecord] = try [.project(ProjectRecord(metadata: metadata("project"), content: content))]
        + tasks.map { id, seconds, status, due in
            .task(TaskRecord(metadata: try metadata(id), content: TaskContent(title: id, projectId: project, status: status, due: due, estimateSeconds: seconds)))
        } + sessions.map { id, task, start, end in
            .session(WorkSessionRecord(metadata: try metadata(id), content: try SessionContent(taskId: DomainID(task),
                timing: .resolved(startAt: Instant(start), endAt: Instant(end), timeZoneId: "America/New_York"))))
        }
    try repository.cache(records)
    let snapshot = repository.snapshot
    return ProjectWorkProjection(project: try #require(snapshot.projectProjections.first), tasks: snapshot.taskProjections,
        sessions: snapshot.scheduleProjection.sessions, now: clock.date, zone: TimeZone(identifier: "America/New_York")!)
}

@Test func hurricaneResearchProjectTotals() throws {
    let work = try projectedWork(tasks: [
        ("Tracks", 2700, .completed, .date(DateOnly("2026-12-14"))),
        ("Map", 5400, .open, .instant(Instant("2026-12-15T17:00:00-05:00"))),
        ("Findings", 1800, .open, .instant(Instant("2026-12-16T16:00:00-05:00"))),
        ("Assumptions", nil, .open, nil)],
        sessions: [
            ("first-map", "Map", "2026-12-14T09:00:00-05:00", "2026-12-14T09:30:00-05:00"),
            ("second-map", "Map", "2026-12-15T10:00:00-05:00", "2026-12-15T10:30:00-05:00")],
        now: "2026-12-14T08:00:00-05:00", target: "2026-12-16")
    #expect(work.completedCount == 1)
    #expect(work.completedSeconds == 2700)
    #expect(work.remainingSeconds == 7200)
    #expect(work.coveredSeconds == 3600)
    #expect(work.unallocatedSeconds == 3600)
    #expect(work.unknownRemainingCount == 1)
    #expect(work.tickets.first { $0.id.rawValue == "Map" }?.sessions.count == 2)
    #expect(work.tickets.first { $0.id.rawValue == "Assumptions" }?.limitedByProjectTarget == true)
}

@Test func riskAndOverlappingCoverageUseRealIntervals() throws {
    func interval(_ start: String, _ end: String) throws -> DateInterval {
        try DateInterval(start: Instant(start).date, end: Instant(end).date)
    }
    let cutoff = try DueValue.instant(Instant("2026-12-14T10:00:00-05:00"))
    let due = ("Due", Int64(4500) as Int64?, TaskStatus.open, cutoff as DueValue?)
    let openings = try [interval("2026-12-14T09:00:00-05:00", "2026-12-14T10:00:00-05:00"),
                        interval("2026-12-14T13:00:00-05:00", "2026-12-14T16:00:00-05:00")]
    for tasks in [[due], [due, ("Backlog", 18_000, .open, nil)]] {
        let work = try projectedWork(tasks: tasks, sessions: [], now: "2026-12-14T09:00:00-05:00")
        #expect(work.risk(available: openings).minimumShortage == 900)
    }

    let overlapping = try projectedWork(tasks: [("Alpha", 7200, .open, nil), ("Beta", 7200, .open, nil)], sessions: [
        ("alpha", "Alpha", "2026-11-01T01:00:00-04:00", "2026-11-01T01:00:00-05:00"),
        ("alpha-duplicate-time", "Alpha", "2026-11-01T01:00:00-04:00", "2026-11-01T01:00:00-05:00"),
        ("beta", "Beta", "2026-11-01T01:30:00-04:00", "2026-11-01T01:30:00-05:00")],
        now: "2026-11-01T00:00:00-04:00")
    #expect(overlapping.coveredSeconds == 3600)
    #expect(overlapping.tickets.map(\.disputed) == [1800, 1800])
    #expect(overlapping.risk(available: []).minimumShortage == nil)

    let spring = try projectedWork(tasks: [("Spring", 7200, .open, nil)], sessions: [
        ("shift", "Spring", "2026-03-08T01:30:00-05:00", "2026-03-08T03:30:00-04:00")],
        now: "2026-03-08T00:00:00-05:00", target: "2026-03-08")
    #expect(spring.coveredSeconds == 3600)
}

@Test func oldAcknowledgmentPreservesAlreadyUpgradedRecordAtSameRevision() throws {
    let workspace = try DomainID("plan-workspace")
    let id = try DomainID("ticket")
    let mutation = try DomainID("old-update")
    let timestamp = try Instant("2026-12-14T12:00:00Z")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
    var state = RepositoryState(binding: binding)
    func meta(_ revision: Int64) -> RecordMetadata {
        RecordMetadata(id: id, workspaceId: workspace, revision: revision, createdAt: timestamp, updatedAt: timestamp)
    }
    try state.cache([.task(TaskRecord(metadata: meta(1), content: TaskContent(title: "Before")))])
    let command = try MutationRequest(mutationId: mutation, workspaceId: workspace, entityId: id, action: "update_task",
                                      expectedRevision: 1, data: ["title": .string("After")])
    let queued = try state.stage(command, entryId: mutation, createdAt: timestamp)

    let legacy = TaskContent(title: "After")
    var upgraded = legacy.json
    upgraded["planning"] = .object(try TicketPlanning(state: .backlog, remainingSeconds: 900, creditSeconds: nil, creditBasis: .none).json)
    let current = try TaskRecord(metadata: meta(2), content: TaskContent(json: upgraded))
    try state.resetToSnapshot(records: [.task(current)], resumeCursor: "upgraded", acquiredAt: timestamp)
    #expect(state.snapshot.outbox.first?.requestBytes == queued.requestBytes)

    let receipt = try MutationReceipt(receiptId: DomainID("old-receipt"), mutationId: mutation, entityId: id,
                                      action: .updateTask, beforeRevision: 1, afterRevision: 2, sequence: 1)
    try state.acknowledgeCanonical(entryId: mutation, receipt: receipt, records: [.task(TaskRecord(metadata: meta(2), content: legacy))])
    #expect(state.snapshot.outbox.isEmpty)
    #expect(state.snapshot.entity(id)?.confirmed == .task(current))
}

private final class MissingPlanningAckProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "planning-ack.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let optedIn = request.value(forHTTPHeaderField: "X-Next-Content-Version") == "1"
            let receipt = try MutationReceipt(receiptId: DomainID("receipt"), mutationId: DomainID("date-edit"),
                entityId: DomainID("project"), action: .updateProject, beforeRevision: 1, afterRevision: 2, sequence: 2)
            let response = HTTPURLResponse(url: request.url!, statusCode: optedIn ? 200 : 500, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONEncoder().encode(receipt))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@Test func plannerWriteRefusesUnversionedAcknowledgment() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MissingPlanningAckProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://planning-ack.invalid")!, session: session,
                                             entityTypes: [.task, .project, .workSession], projectPlanning: true)
    let command = try MutationRequest(mutationId: DomainID("date-edit"), workspaceId: DomainID("workspace"),
        entityId: DomainID("project"), action: "update_project", expectedRevision: 1,
        data: ["planning": .object(ProjectDates(start: nil, target: DateOnly("2026-12-17")).json)])
    let result = try await transport.pushMutation(JSONEncoder().encode(command), bearerToken: "synthetic")
    guard case .failure(.invalidPayload("Missing project planning acknowledgment")) = result else {
        Issue.record("An explicit planning write requires a versioned acknowledgment")
        return
    }
}

@Test func searchesWorkspaceTermsAcrossTitlesProjectsNotesAndTags() {
    let task = TaskContent(title: "Résumé", descriptionMarkdown: "Check the regional details", tags: ["Review"])
    #expect(task.matchesSearch("resume console review regional", projectTitle: "Console migration"))
    #expect(!task.matchesSearch("Console unknown", projectTitle: "Console migration"))
    #expect(task.matchesSearch("   ", projectTitle: "Console migration"))
}

@Test func indexedProjectionPreservesQueueOrderAndParentSessionState() async throws {
    let workspace = try DomainID("indexed-workspace")
    let repo = InMemoryRepository(binding: WorkspaceBinding(subject: UUID(), workspaceId: workspace))
    let now = try Instant("2026-12-15T10:00:00Z")
    let parent = try DomainID("parent")
    let session = try DomainID("session")
    func metadata(_ id: DomainID) -> RecordMetadata {
        RecordMetadata(id: id, workspaceId: workspace, revision: 1, createdAt: now, updatedAt: now)
    }
    let timing = try SessionContent(taskId: parent, timing: .resolved(startAt: Instant("2027-01-01T10:00:00Z"),
        endAt: Instant("2027-01-01T11:00:00Z"), timeZoneId: "UTC"))
    try await repo.cacheConfirmed([
        .task(TaskRecord(metadata: metadata(parent), content: TaskContent(title: "Parent"))),
        .session(WorkSessionRecord(metadata: metadata(session), content: timing))
    ])
    let mutation = try DomainID("session-edit")
    let edited = try MutationRequest(mutationId: mutation, workspaceId: workspace, entityId: session, action: "update_session",
        expectedRevision: 1, data: ["timing": timing.json["timing"]!])
    _ = try await repo.stage(edited, entryId: mutation, createdAt: now)
    try await repo.transition(mutation, to: .permissionRequired, error: nil)
    for id in ["z-first", "a-second"] {
        let identity = try DomainID(id)
        let capture = try MutationRequest(mutationId: identity, workspaceId: workspace, entityId: identity,
            action: "create_task", expectedRevision: 0, data: ["title": .string(id)])
        _ = try await repo.stage(capture, entryId: identity, createdAt: now)
    }
    let snapshot = await repo.snapshot()
    let all = snapshot.taskAndScheduleProjections()
    #expect(all.tasks.map { $0.id.rawValue } == ["z-first", "a-second", "parent"])
    #expect(all.tasks.last?.pendingState == .permissionRequired)
    #expect(all.schedule.sessions.first?.pendingState == .permissionRequired)
    #expect(all.tasks.allSatisfy { snapshot.pendingState(for: $0.id) == $0.pendingState })
}

@Test func cachingAnInstantPreservesWirePrecisionAndComparison() throws {
    let offset = try Instant("2026-12-15T09:00:00.375-05:00")
    let utc = try Instant("2026-12-15T14:00:00.375Z")
    #expect(offset.date == utc.date)
    #expect(offset != utc)
    #expect(Set([offset, utc]).count == 2)
    let seconds = Instant(date: offset.date)
    let fractions = Instant(date: offset.date, fractionalSeconds: true)
    #expect(try Instant(seconds.rawValue).date == seconds.date)
    #expect(try Instant(fractions.rawValue).date == fractions.date)
    #expect(seconds < fractions)
    #expect(try JSONDecoder().decode(Instant.self, from: JSONEncoder().encode(offset)) == offset)
}

@Test func concurrentInstantReadersKeepOffsetAndFractionalParsing() async throws {
    let raw = ["2026-11-01T01:10:00-04:00", "2026-11-01T01:10:00-05:00",
               "2026-11-01T05:10:00.375Z", "2026-11-01T05:10:00Z"]
    let dates = try await withThrowingTaskGroup(of: [Instant].self) { group in
        for _ in 0..<16 {
            group.addTask { try raw.map(Instant.init) }
        }
        var results: [[Instant]] = []
        for try await result in group { results.append(result) }
        return results
    }
    #expect(dates.count == 16)
    for results in dates {
        #expect(results.map(\.rawValue) == raw)
        #expect(results[1].date.timeIntervalSince(results[0].date) == 3600)
        #expect(results[2].date.timeIntervalSince(results[3].date) == 0.375)
        #expect(results[0].date == results[3].date)
    }
    #expect(throws: RepositoryError.invalidValue("instant")) { try Instant("2026-11-01T01:10:00") }
}
