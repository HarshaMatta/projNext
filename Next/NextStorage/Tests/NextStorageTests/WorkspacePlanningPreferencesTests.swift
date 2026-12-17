import Foundation
import Testing
import NextDomain

@Test func planningPreferencesRespectLocalWeekdaysBreaksAndDateOverrides() throws {
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    var profile = WorkspacePlanningPreferences()
    profile.timeZoneIdentifier = zone.identifier
    profile.overrides = try [
        .init(date: DateOnly("2026-12-19"), hours: .init(start: 600, end: 660)),
        .init(date: DateOnly("2026-12-21"), hours: nil)
    ]
    let early = try Instant("2026-12-18T08:30:00-05:00").date
    let windows = profile.openings(days: 4, starting: early, noEarlierThan: early, deviceZone: .gmt)
    let expected = try [
        DateInterval(start: Instant("2026-12-18T14:00:00Z").date, end: Instant("2026-12-18T17:00:00Z").date),
        DateInterval(start: Instant("2026-12-18T18:00:00Z").date, end: Instant("2026-12-18T22:00:00Z").date),
        DateInterval(start: Instant("2026-12-19T15:00:00Z").date, end: Instant("2026-12-19T16:00:00Z").date)
    ]
    #expect(windows == expected)
    #expect(try JSONDecoder().decode(WorkspacePlanningPreferences.self, from: JSONEncoder().encode(profile)) == profile)
    profile.overrides.append(profile.overrides[0])
    #expect(!profile.valid)
    #expect(profile.openings(days: 4, starting: early, noEarlierThan: early).isEmpty)
}

@Test func calendarBusyConstrainsAvailableWindowsButDoesNotCreateWork() throws {
    let day = try DateOnly("2026-12-18")
    let fixed = try Instant("2026-12-18T09:00:00Z").date
    let busy = try DateInterval(start: Instant("2026-12-18T10:00:00Z").date, end: Instant("2026-12-18T12:30:00Z").date)
    let openings = AvailabilitySchedule.default.freeTimeWindows(on: day, existingSessions: [], externalBusy: [busy])
    #expect(openings.map { [$0.start, $0.end] } == [[540, 600], [780, 1020]])
    let bookings = PlanningBookings(sessions: [], now: fixed)
    let offered = DateInterval(start: fixed, duration: 7200)
    #expect(bookings.availableSeconds(in: [offered], before: offered.end, externalBusy: [busy, busy]) == 3600)
    #expect(bookings.sessionsByTask.isEmpty)
}
