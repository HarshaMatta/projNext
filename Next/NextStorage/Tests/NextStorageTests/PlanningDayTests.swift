import Foundation
import Testing
@testable import NextDomain

struct PlanningDayTests {
    let day = try! DateOnly("2026-11-10")
    let hours = AvailabilitySchedule.default

    func block(_ start: String, _ end: String, id: String = "s") throws -> SessionProjection {
        try SessionProjection(id: DomainID(id), taskId: DomainID("map"),
            timing: .resolved(startAt: Instant(start), endAt: Instant(end), timeZoneId: "UTC"),
            pendingState: nil, localActionStatus: nil, importProvenance: nil)
    }

    @Test func outsideWorkNeverAddsCapacity() throws {
        let evening = try block("2026-11-10T18:00:00Z", "2026-11-10T19:00:00Z")
        let full = try block("2026-11-10T09:00:00Z", "2026-11-10T17:00:00Z")
        let gaps = hours.freeTimeWindows(on: day, existingSessions: [evening])
        #expect(gaps.map { $0.start..<$0.end } == [540..<720, 780..<1020])
        #expect(hours.freeTimeWindows(on: day, existingSessions: [full, evening]).isEmpty)
    }

    @Test func clipBothEndsAndRoundBusyTimeOutward() throws {
        let early = try block("2026-11-09T23:00:00Z", "2026-11-10T10:00:01Z")
        let late = try block("2026-11-10T15:59:59Z", "2026-11-11T08:00:00Z")
        let gaps = hours.freeTimeWindows(on: day, existingSessions: [early, late])
        #expect(gaps.map { $0.start..<$0.end } == [601..<720, 780..<959])
        let all = try block("2026-11-09T23:00:00Z", "2026-11-11T10:00:00Z")
        #expect(hours.freeTimeWindows(on: day, existingSessions: [all]).isEmpty)
    }
}
