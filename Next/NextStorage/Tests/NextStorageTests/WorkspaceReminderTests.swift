import Foundation
import Testing
import NextDomain

@Test func remindersRespectPreferencesAndRemoveCompletedOrDeletedWork() throws {
    let workspace = try DomainID("reminder-workspace")
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    let now = try Instant("2026-11-01T00:00:00-04:00")
    var state = RepositoryState(binding: WorkspaceBinding(subject: UUID(), workspaceId: workspace))
    func meta(_ id: String, revision: Int64 = 1, deletedAt: Instant? = nil) throws -> RecordMetadata {
        try RecordMetadata(id: DomainID(id), workspaceId: workspace, revision: revision, createdAt: now, updatedAt: now,
            deletedAt: deletedAt, purgeAfter: deletedAt.map { _ in try! Instant("2026-12-01T00:00:00-05:00") })
    }
    let ticket = try DomainID("due-ticket")
    let timing = try SessionTiming.resolved(startAt: Instant("2026-11-01T01:30:00-04:00"),
        endAt: Instant("2026-11-01T01:30:00-05:00"), timeZoneId: zone.identifier)
    let unresolved = try SessionTiming.legacyLocalUnresolved(localDate: DateOnly("2026-11-01"), startMinute: 60, endMinute: 90, timeZoneId: nil)
    let due = try DueValue.date(DateOnly("2026-11-01"))
    try state.cache([
        .task(TaskRecord(metadata: meta(ticket.rawValue), content: TaskContent(title: "Private title", due: due))),
        .session(WorkSessionRecord(metadata: meta("session"), content: SessionContent(taskId: ticket, timing: timing))),
        .session(WorkSessionRecord(metadata: meta("unresolved"), content: SessionContent(taskId: ticket, timing: unresolved))),
    ])
    var preferences = WorkspaceReminderPreferences()
    func reminders() -> [WorkspaceReminder] {
        WorkspaceReminder.reminders(snapshot: state.snapshot, preferences: preferences, now: now.date, zone: zone)
    }
    #expect(reminders().isEmpty)
    preferences.sessions = true
    #expect(reminders().count == 1)
    #expect(reminders().first?.fireAt == (try Instant("2026-11-01T01:30:00-04:00")).date)
    preferences.missedSessions = true
    preferences.deadlines = true
    preferences.mornings = true
    let combined = reminders()
    #expect(combined.first(where: { $0.kind == .checkIn })?.fireAt == (try Instant("2026-11-01T01:40:00-05:00")).date)
    #expect(combined.first(where: { $0.kind == .deadline })?.fireAt == (try Instant("2026-11-01T09:00:00-05:00")).date)
    #expect(combined.first(where: { $0.kind == .morning })?.fireAt == (try Instant("2026-11-01T08:00:00-05:00")).date)
    #expect(combined == reminders())
    #expect(Set(combined.map(\.key)).count == combined.count)
    #expect(!combined.contains { $0.key.contains("unresolved") || $0.key.contains("Private") })

    try state.cache([.session(WorkSessionRecord(metadata: meta("session", revision: 2, deletedAt: now),
                   content: SessionContent(taskId: ticket, timing: timing)))])
    #expect(reminders().allSatisfy { $0.kind == .deadline || $0.kind == .morning })
    try state.cache([.task(TaskRecord(metadata: meta(ticket.rawValue, revision: 2),
        content: TaskContent(title: "Private title", status: .completed, due: due)))])
    #expect(reminders().allSatisfy { $0.kind == .morning })
}
