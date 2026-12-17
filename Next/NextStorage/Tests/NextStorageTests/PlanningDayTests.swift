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

    func ticket(_ id: String, priority: Priority = .p2, due: DueValue? = nil, minutes: Int64? = 60) throws -> TaskProjection {
        try TaskProjection(id: DomainID(id), content: TaskContent(title: id, due: due, priority: priority,
            estimateSeconds: minutes.map { $0 * 60 }), confirmedRevision: 1, localVersion: 1,
            pendingState: nil, localActionStatus: nil, importProvenance: nil)
    }

    @Test func usePriorityWhenDeadlinesCanWaitAndLeaveRoomForToday() throws {
        let tickets = try [ticket("errand", priority: .p4, due: .date(DateOnly("2026-11-12"))),
                           ticket("map", priority: .p1), ticket("apply", priority: .p3, due: .date(day))]
        let now = try Instant("2026-11-10T09:00:01Z").date
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tickets, existingSessions: [],
            targetDates: [day], notBefore: now)
        #expect(proposals.map(\.taskTitle) == ["apply", "map", "errand"])
        #expect(proposals.map(\.startMinute) == [541, 601, 780])
    }

    @Test func onlyUsableFutureBookingsReduceEffort() throws {
        let task = try ticket("map", due: .instant(Instant("2026-11-10T11:00:00Z")), minutes: 90)
        let sessions = try [
            block("2026-11-10T07:00:00Z", "2026-11-10T08:00:00Z"),
            block("2026-11-10T09:00:00Z", "2026-11-10T09:30:00Z"),
            block("2026-11-10T09:10:00Z", "2026-11-10T09:20:00Z"),
            block("2026-11-10T13:00:00Z", "2026-11-10T14:00:00Z")
        ]
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: [task], existingSessions: sessions,
            targetDates: [day], notBefore: Instant("2026-11-10T09:00:00Z").date)
        #expect(proposals.map { $0.startMinute..<$0.endMinute } == [570..<630])
    }

    @Test func noLateOrPastPlacements() throws {
        let tasks = try [ticket("old", due: .date(DateOnly("2026-11-09"))),
                         ticket("soon", due: .instant(Instant("2026-11-10T06:30:00-05:00")))]
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tasks, existingSessions: [],
            targetDates: [day], notBefore: Instant("2026-11-10T10:30:01Z").date)
        #expect(proposals.isEmpty)
    }

    @Test func midnightAndZoneBoundaries() throws {
        let local = try PlanningDay(day, timeZone: #require(TimeZone(identifier: "America/New_York")))
        let ending = try block("2026-11-10T04:30:00Z", "2026-11-10T05:00:00Z")
        let crossing = try block("2026-11-10T04:30:00Z", "2026-11-10T05:00:01Z")
        #expect(!local.overlaps(ending.timing))
        #expect(local.overlaps(crossing.timing))
        #expect(local.contains(.date(day)))
        #expect(try !local.contains(.instant(Instant("2026-11-10T04:59:59Z"))))
        #expect(try local.contains(.instant(Instant("2026-11-11T04:59:59Z"))))
        let unresolved = SessionTiming.legacyLocalUnresolved(localDate: day, startMinute: 20, endMinute: 45, timeZoneId: nil)
        #expect(local.overlaps(unresolved))
    }

    @Test func springGapIsNotAWorkHour() throws {
        let schedule = AvailabilitySchedule(workStartMinute: 120, workEndMinute: 180, activeWeekdayIndexes: [1],
            defaultTimeZoneIdentifier: "America/New_York")
        let result = try SchedulingConstraintSolverV2.proposeSchedule(tasks: [ticket("gap")], existingSessions: [],
            targetDates: [DateOnly("2026-03-08")], availability: schedule)
        #expect(result.isEmpty)
    }

    @Test func aClockChangeDoesNotHideLaterValidTime() throws {
        for date in ["2026-03-08", "2026-11-01"] {
            let schedule = AvailabilitySchedule(workStartMinute: 90, workEndMinute: 240, activeWeekdayIndexes: [1],
                defaultTimeZoneIdentifier: "America/New_York")
            let result = try SchedulingConstraintSolverV2.proposeSchedule(tasks: [ticket("map")], existingSessions: [],
                targetDates: [DateOnly(date)], availability: schedule)
            #expect(result.count == 1)
            if date == "2026-03-08" { #expect(result.first?.startMinute == 180) }
            if case let .resolved(start, end, _) = result.first?.timing {
                #expect(end.date.timeIntervalSince(start.date) == 3600)
            }
        }
    }

    @Test func agendaKeepsDeadlinesAndSessionsIndependentAndChronological() throws {
        let map = try DomainID("map")
        let due = DeadlineProjection(taskId: map, due: .date(day), pendingState: nil, localActionStatus: nil, importProvenance: nil)
        let schedule = try ScheduleProjection(deadlines: [due], sessions: [
            block("2026-11-10T15:00:00Z", "2026-11-10T16:00:00Z", id: "a"),
            block("2026-11-09T23:00:00Z", "2026-11-10T01:00:00Z", id: "z"),
            block("2026-11-11T00:00:00Z", "2026-11-11T00:30:00Z", id: "b")
        ])
        let local = try PlanningDay(day, timeZone: .gmt)
        let today = schedule.agenda(on: local, openTaskIDs: [map], timeZone: .gmt)
        #expect(today.sessions.map(\.id.rawValue) == ["z", "a"])
        #expect(today.deadlines == [due])
        let closed = schedule.agenda(on: local, openTaskIDs: [], timeZone: .gmt)
        #expect(closed.sessions.isEmpty && closed.deadlines.isEmpty)
        #expect(schedule.agenda(openTaskIDs: [], timeZone: .gmt).sessions.map(\.id.rawValue) == ["z", "a", "b"])
    }

    @Test func splitAcrossDistinctDaysReservesTomorrowBeforeOptionalWork() throws {
        let next = try DateOnly("2026-11-11")
        let jobs = try [ticket("optional", priority: .p1), ticket("research", priority: .p4,
            due: .instant(Instant("2026-11-11T09:30:00Z")), minutes: 105)]
        let windows = [day: [570..<600, 540..<585, 780..<795], next: [540..<660]]
        let result = try SchedulingConstraintSolverV2.proposeSchedule(tasks: jobs, existingSessions: [],
            targetDates: [next, day, day], openings: windows, splitWork: true)
        #expect(result.map(\.taskTitle) == ["research", "research", "research", "optional"])
        #expect(result.map { $0.startMinute..<$0.endMinute } == [540..<600, 780..<795, 540..<570, 570..<630])
    }

    @Test func splitRespectsBookingsUnknownEffortAndDeadline() throws {
        let jobs = try [ticket("map", due: .instant(Instant("2026-11-10T10:15:00Z")), minutes: 120),
                        ticket("unknown", minutes: nil)]
        let fixed = try block("2026-11-10T09:30:00Z", "2026-11-10T10:00:00Z")
        let result = try SchedulingConstraintSolverV2.proposeSchedule(tasks: jobs, existingSessions: [fixed],
            targetDates: [day], openings: [day: [540..<720]], splitWork: true)
        #expect(result.map { $0.startMinute..<$0.endMinute } == [540..<570, 600..<615, 615..<645])
    }
    @Test func springWindowCanFinishAtClockJump() throws {
        let schedule = AvailabilitySchedule(workStartMinute: 90, workEndMinute: 180,
            activeWeekdayIndexes: [1], defaultTimeZoneIdentifier: "America/New_York")
        let result = try SchedulingConstraintSolverV2.proposeSchedule(tasks: [ticket("map", minutes: 30)],
            existingSessions: [], targetDates: [DateOnly("2026-03-08")], availability: schedule)
        let first = try #require(result.first)
        guard case let .resolved(a, b, _) = first.timing else { Issue.record("Missing resolved timing"); return }
        #expect(b.date.timeIntervalSince(a.date) == 1800)
        #expect(try b.date == Instant("2026-03-08T07:00:00Z").date)
    }

    @Test func distantLowPriorityDeadlineDoesNotDisplacePriorityWhenLaterDaysHaveSlack() throws {
        let later = try DateOnly("2026-11-13") // Friday (active weekday in default schedule)
        let jobs = try [
            ticket("urgentP1", priority: .p1, due: nil, minutes: 60),
            ticket("errandP4", priority: .p4, due: .date(later), minutes: 30)
        ]
        let windows = [day: [540..<600], later: [540..<1020]]
        let result = try SchedulingConstraintSolverV2.proposeSchedule(
            tasks: jobs, existingSessions: [], targetDates: [day, later], openings: windows, splitWork: true
        )
        #expect(result.map(\.taskTitle) == ["urgentP1", "errandP4"])
        #expect(result.map(\.date) == [day, later])
    }
}
