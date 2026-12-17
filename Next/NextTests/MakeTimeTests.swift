import Foundation
#if os(macOS)
import SwiftUI
import AppKit
#endif
import NextDomain
import NextStorage
import XCTest
@testable import Next

@MainActor
final class MakeTimeTests: XCTestCase {
    private let binding = WorkspaceBinding(subject: UUID(), workspaceId: try! DomainID("make-time"))
    private let fixed = try! Instant("2026-12-01T09:00:00Z")

    private func metadata(_ name: String, revision: Int64 = 1) throws -> RecordMetadata {
        try RecordMetadata(id: DomainID(name), workspaceId: binding.workspaceId, revision: revision, createdAt: fixed, updatedAt: fixed)
    }

    private func records() throws -> [DomainRecord] {
        try [
            .task(TaskRecord(metadata: metadata("map"), content: TaskContent(title: "Map", due: .date(DateOnly("2099-01-09")),
                priority: .p1, estimateSeconds: 3600))),
            .task(TaskRecord(metadata: metadata("apply"), content: TaskContent(title: "Application", due: .date(DateOnly("2099-01-05")),
                priority: .p3, estimateSeconds: 3600))),
            .task(TaskRecord(metadata: metadata("misc"), content: TaskContent(title: "Supplies")))
        ]
    }

    private func preview(_ model: RepositoryWorkspaceModel, hours: Double = 2) throws -> MakeTimePlan {
        let start = try Instant("2099-01-05T09:00:00Z").date
        return try MakeTimePlan(snapshot: XCTUnwrap(model.snapshot), tasks: model.sessionTaskChoices,
                                start: start, end: start.addingTimeInterval(3600 * hours), zone: .gmt, now: fixed.date)
    }

    func testCalendarBusyTimeAndLateChangesDoNotCreateAnOverlappingBooking() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let repo = try SQLiteRepository(databaseURL: url, binding: binding)
        try await repo.cacheConfirmed(records())
        var calendarReading: [DateInterval]? = []
        let model = RepositoryWorkspaceModel(repository: repo, calendarBusy: { _ in calendarReading })
        var preferences = WorkspacePlanningPreferences()
        preferences.externalCalendar = true
        model.planningPreferences = preferences
        await model.refresh()
        let start = try Instant("2099-01-05T09:00:00Z").date
        let external = DateInterval(start: start, duration: 3600)
        let window = DateInterval(start: start, duration: 7200)
        let plan = try MakeTimePlan(snapshot: XCTUnwrap(model.snapshot), tasks: model.sessionTaskChoices.filter { $0.id.rawValue == "apply" },
            windows: [window], zone: .gmt, now: fixed.date, externalBusy: [external], checkedCalendar: true)
        let choice = try XCTUnwrap(plan.choices.first)
        XCTAssertEqual(choice.start, external.end)
        XCTAssertTrue(choice.review.checkedCalendar)
        calendarReading = nil
        let unavailable = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start, end: choice.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertFalse(unavailable)
        calendarReading = [DateInterval(start: choice.start, end: choice.end)]
        let occupied = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start, end: choice.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertFalse(occupied)
        XCTAssertTrue(model.errorMessage?.contains("Apple Calendar is busy") == true)
        let blocked = try await repo.snapshot()
        XCTAssertTrue(blocked.outbox.isEmpty)
        calendarReading = []
        let saved = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start, end: choice.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertTrue(saved)
        try await repo.close()
    }

    func testShortfallOffersPostponementAndAnAdditionalOpeningWithoutWriting() async throws {
        let repo = InMemoryRepository(binding: binding)
        let due = try DueValue.instant(Instant("2099-01-05T17:00:00Z"))
        try await repo.cacheConfirmed([
            .task(TaskRecord(metadata: metadata("urgent"), content: TaskContent(title: "Urgent", due: due, priority: .p1, estimateSeconds: 10800))),
            .task(TaskRecord(metadata: metadata("low"), content: TaskContent(title: "Low", due: due, priority: .p4, estimateSeconds: 10800)))
        ])
        let snapshot = await repo.snapshot()
        let start = try Instant("2099-01-05T09:00:00Z").date
        let fourHours = DateInterval(start: start, duration: 14400)
        let plan = try MakeTimePlan(snapshot: snapshot, tasks: snapshot.taskProjections, windows: [fourHours],
            zone: .gmt, now: fixed.date)
        XCTAssertEqual(plan.shortfall, 120)
        XCTAssertEqual(plan.capacityAlternatives?.postpone?.content.title, "Low")
        let extra = try XCTUnwrap(plan.capacityAlternatives?.extraOpening)
        XCTAssertEqual(extra.start, fourHours.end)
        XCTAssertEqual(extra.duration, 7200)
        let revised = try MakeTimePlan(snapshot: snapshot, tasks: snapshot.taskProjections, windows: [fourHours, extra],
            zone: .gmt, now: fixed.date)
        XCTAssertEqual(revised.shortfall, 0)
        let after = await repo.snapshot()
        XCTAssertEqual(after, snapshot)
    }

    func testBacklogNeedsAnExplicitSelectionForMakeTime() async throws {
        let repo = InMemoryRepository(binding: binding)
        let record = try TaskRecord(metadata: metadata("backlog"), content: TaskContent(title: "Later"))
        var wire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(record))
        wire["planning"] = .object(try TicketPlanning(state: .backlog, remainingSeconds: nil, creditSeconds: nil, creditBasis: .none).json)
        let task = try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(wire))
        try await repo.cacheConfirmed([.task(task)] + records())
        let snapshot = await repo.snapshot()
        var selection = PlanningSelection()
        let row = try XCTUnwrap(snapshot.taskProjections.first { $0.id == task.metadata.id })
        XCTAssertFalse(selection.includes(row))
        XCTAssertFalse(selection.candidates(in: snapshot.taskProjections).contains(row))
        selection.include(row, enabled: true)
        XCTAssertTrue(selection.candidates(in: snapshot.taskProjections).contains(row))
        selection.include(row, enabled: false)
        selection.focus = row.id
        XCTAssertEqual(selection.candidates(in: snapshot.taskProjections), [row])
    }

    func testLaterSpaceCannotHideEarlyDeficitOrDuplicateOverlappingAvailability() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let before = try XCTUnwrap(model.snapshot)
        let start = try Instant("2099-01-05T09:00:00Z").date
        let tomorrow = start.addingTimeInterval(86400)
        let windows = [DateInterval(start: tomorrow, duration: 10800),
                       DateInterval(start: start, duration: 1800),
                       DateInterval(start: start.addingTimeInterval(900), duration: 1800)]
        let plan = try MakeTimePlan(snapshot: before, tasks: model.sessionTaskChoices, windows: windows,
                                    zone: .gmt, now: fixed.date)
        XCTAssertEqual(plan.shortfall, 15)
        let late = try MakeTimePlan(snapshot: before, tasks: model.sessionTaskChoices,
            windows: [windows[0]], zone: .gmt, now: fixed.date)
        XCTAssertEqual(late.shortfall, 60)
        XCTAssertEqual(plan.freeMinutes, 225)
        XCTAssertEqual(plan.choices.first?.end, start.addingTimeInterval(2700))
        XCTAssertTrue(plan.unplaced.contains { $0.contains("Application") && $0.contains("15 min") })
        XCTAssertEqual(plan.choices.last?.review.day.date.rawValue, "2099-01-06")
        XCTAssertThrowsError(try plan.choices.first?.review.validate(in: before, start: tomorrow,
            end: tomorrow.addingTimeInterval(900), now: fixed.date))
        let after = try await repo.snapshot()
        XCTAssertEqual(before, after)
    }

    func testManualBookingAndResizeCheckFreshIntervalsWithoutBlockingAdjacentSessions() async throws {
        let start = try Instant("2099-01-05T09:00:00Z").date
        let repo = InMemoryRepository(binding: binding)
        func booked(_ id: String, task: String, offset: TimeInterval) throws -> DomainRecord {
            .session(try WorkSessionRecord(metadata: metadata(id), content: SessionContent(taskId: DomainID(task),
                timing: .resolved(startAt: Instant(date: start.addingTimeInterval(offset)),
                                  endAt: Instant(date: start.addingTimeInterval(offset + 3600)), timeZoneId: "UTC"))))
        }
        try await repo.cacheConfirmed(records() + [booked("mine", task: "map", offset: 0)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        // Another writer takes a slot while the ordinary editor is open.
        try await repo.cacheConfirmed([booked("other", task: "apply", offset: 5400)])
        let before = try await repo.snapshot()
        let task = try DomainID("map"), mine = try DomainID("mine")
        let added = await model.saveWorkSession(id: nil, taskId: task, start: start.addingTimeInterval(5400),
            end: start.addingTimeInterval(7200), timeZoneId: "Asia/Tokyo", reviewedRevision: nil)
        XCTAssertFalse(added)
        XCTAssertTrue(model.errorMessage?.contains("occupies") == true)
        let resized = await model.saveWorkSession(id: mine, taskId: task, start: start,
            end: start.addingTimeInterval(5401), timeZoneId: "UTC", reviewedRevision: 1)
        XCTAssertFalse(resized)
        let unchanged = try await repo.snapshot()
        XCTAssertEqual(unchanged.outbox, before.outbox)
        XCTAssertEqual(unchanged.entities, before.entities)
        let adjacent = await model.saveWorkSession(id: mine, taskId: task, start: start,
            end: start.addingTimeInterval(5400), timeZoneId: "UTC", reviewedRevision: 1)
        XCTAssertTrue(adjacent, model.errorMessage ?? "")
        XCTAssertEqual(model.snapshot?.outbox.map(\.request.entityId), [mine])
    }

    func testUnresolvedBookingOccupiesBothOccurrencesOfRepeatedHour() async throws {
        let repo = InMemoryRepository(binding: binding)
        let day = try DateOnly("2026-11-01")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let task = try DomainID("map")
        let imported = WorkSessionRecord(metadata: try metadata("legacy"),
            content: SessionContent(taskId: task, timing: .legacyLocalUnresolved(
                localDate: day, startMinute: 75, endMinute: 105, timeZoneId: nil)))
        try await repo.cacheConfirmed(records() + [.session(imported)])
        let before = try await repo.snapshot()
        let projection = before.scheduleProjection

        for hour in ["05", "06"] {
            let start = try Instant("2026-11-01T\(hour):20:00Z").date
            let end = try Instant("2026-11-01T\(hour):40:00Z").date
            XCTAssertThrowsError(try projection.validateManualBooking(id: nil, start: start, end: end, zone: zone))
        }
        let from = try Instant("2026-11-01T06:45:00Z").date
        let to = try Instant("2026-11-01T07:00:00Z").date
        XCTAssertNoThrow(try projection.validateManualBooking(id: nil, start: from, end: to, zone: zone))
        let after = try await repo.snapshot()
        XCTAssertEqual(before, after)
    }

    func testRemoteOverlapsRemainVisibleAndZoneOnlyEditKeepsInstants() async throws {
        let repo = InMemoryRepository(binding: binding)
        let start = try Instant("2099-01-05T09:00:00.500Z").date
        func block(_ name: String, from: Double, to: Double) throws -> DomainRecord {
            .session(try WorkSessionRecord(metadata: metadata(name), content: SessionContent(taskId: DomainID("map"),
                timing: .resolved(startAt: Instant(date: start.addingTimeInterval(from), fractionalSeconds: true),
                                  endAt: Instant(date: start.addingTimeInterval(to), fractionalSeconds: true), timeZoneId: "UTC"))))
        }
        try await repo.cacheConfirmed(records() + [block("outer", from: 0, to: 3600), block("first", from: 60, to: 120),
            block("last", from: 3500, to: 3600), block("next", from: 3600, to: 4000)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let before = try XCTUnwrap(model.snapshot)
        XCTAssertEqual(Set(before.scheduleProjection.overlappingSessionIDs.map(\.rawValue)), ["outer", "first", "last"])
        let saved = try await model.saveWorkSession(id: DomainID("outer"), taskId: DomainID("map"), start: start,
            end: start.addingTimeInterval(3600), timeZoneId: "Asia/Tokyo", reviewedRevision: 1)
        XCTAssertTrue(saved, model.errorMessage ?? "")
        let updated = try XCTUnwrap(model.snapshot?.scheduleProjection.sessions.first { $0.id.rawValue == "outer" })
        guard case let .resolved(a, b, zone) = updated.timing else { return XCTFail("Lost a resolved interval") }
        XCTAssertEqual(a.date, start)
        XCTAssertEqual(b.date, start.addingTimeInterval(3600))
        XCTAssertEqual(zone, "Asia/Tokyo")
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
    }

    func testApprovedMovePreservesIdentitySiblingAndDeadline() async throws {
        let repo = InMemoryRepository(binding: binding)
        func booking(_ id: String, _ start: String, _ end: String) throws -> DomainRecord {
            try .session(WorkSessionRecord(metadata: metadata(id), content: SessionContent(taskId: DomainID("map"),
                timing: .resolved(startAt: Instant(start), endAt: Instant(end), timeZoneId: "UTC"))))
        }
        try await repo.cacheConfirmed(records() + [
            booking("flex", "2099-01-05T09:00:00Z", "2099-01-05T09:30:00.500Z"),
            booking("fixed", "2099-01-05T09:30:00.500Z", "2099-01-05T10:30:00Z")])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let before = try XCTUnwrap(model.snapshot)
        let session = try XCTUnwrap(before.scheduleProjection.sessions.first { $0.id.rawValue == "flex" })
        let move = try XCTUnwrap(SessionMove(session, in: before))
        let plan = try MakeTimePlan(snapshot: before, tasks: model.sessionTaskChoices,
            windows: [DateInterval(start: move.original.start, duration: 10800)], zone: .gmt, now: fixed.date, move: move)
        let alternative = try XCTUnwrap(plan.choices.first)
        XCTAssertEqual(alternative.start, move.original.start.addingTimeInterval(5400))
        XCTAssertEqual(alternative.end.timeIntervalSince(alternative.start), 1800.5)
        XCTAssertThrowsError(try alternative.review.validate(in: before, start: alternative.start,
            end: alternative.end.addingTimeInterval(60), now: fixed.date))
        let previewed = try await repo.snapshot()
        XCTAssertEqual(previewed, before)
        let saved = await model.saveWorkSession(id: session.id, taskId: session.taskId,
            start: alternative.start, end: alternative.end, timeZoneId: "UTC",
            reviewedRevision: move.revision, review: alternative.review)
        XCTAssertTrue(saved, model.errorMessage ?? "")
        let after = try await repo.snapshot()
        XCTAssertEqual(after.outbox.map(\.request.action), [.updateSession])
        XCTAssertEqual(after.outbox.first?.request.entityId, session.id)
        guard case let .resolved(savedStart, savedEnd, _)? = after.scheduleProjection.sessions.first(where: { $0.id == session.id })?.timing
        else { return XCTFail("Missing moved session") }
        XCTAssertEqual(savedEnd.date.timeIntervalSince(savedStart.date), 1800.5)
        XCTAssertEqual(after.scheduleProjection.sessions.filter { $0.id != session.id },
                       before.scheduleProjection.sessions.filter { $0.id != session.id })
        XCTAssertEqual(after.scheduleProjection.deadlines.map(\.taskId), before.scheduleProjection.deadlines.map(\.taskId))
        XCTAssertEqual(after.scheduleProjection.deadlines.map(\.due), before.scheduleProjection.deadlines.map(\.due))
        XCTAssertEqual(after.scheduleProjection.deadlines.first { $0.taskId == session.taskId }?.pendingState, .pending)
        XCTAssertThrowsError(try alternative.review.validate(in: after, start: alternative.start,
            end: alternative.end, now: fixed.date))
    }

    func testAdjustedMoveWithSubMillisecondPickerNoisePreservesDuration() async throws {
        let repo = InMemoryRepository(binding: binding)
        let flex = try WorkSessionRecord(metadata: metadata("flex"), content: SessionContent(taskId: DomainID("map"),
            timing: .resolved(startAt: Instant("2099-01-05T09:00:00Z"), endAt: Instant("2099-01-05T09:30:00.500Z"), timeZoneId: "UTC")))
        try await repo.cacheConfirmed(records() + [.session(flex)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let snapshot = try XCTUnwrap(model.snapshot)
        let session = try XCTUnwrap(snapshot.scheduleProjection.sessions.first)
        let move = try XCTUnwrap(SessionMove(session, in: snapshot))
        let plan = try MakeTimePlan(snapshot: snapshot, tasks: model.sessionTaskChoices,
            windows: [DateInterval(start: move.original.start, duration: 10800)], zone: .gmt, now: fixed.date, move: move)
        let alternative = try XCTUnwrap(plan.choices.first)
        let noisyStart = alternative.start.addingTimeInterval(0.9994)
        let adjusted = SessionMove.adjustedInterval(from: noisyStart, duration: move.original.duration)
        let saved = await model.saveWorkSession(id: session.id, taskId: session.taskId,
            start: adjusted.start, end: adjusted.end, timeZoneId: "UTC",
            reviewedRevision: move.revision, review: alternative.review)
        XCTAssertTrue(saved, model.errorMessage ?? "")
        guard case let .resolved(savedStart, savedEnd, _)? = model.snapshot?.scheduleProjection.sessions.first?.timing
        else { return XCTFail("Missing moved session") }
        XCTAssertEqual(savedEnd.date.timeIntervalSince(savedStart.date), 1800.5)
    }

    func testBottleneckSuggestsMovingLowerUrgencySessionAndReevaluates() async throws {
        let repo = InMemoryRepository(binding: binding)
        let admin = try TaskRecord(metadata: metadata("admin"), content: TaskContent(title: "Admin", priority: .p4, estimateSeconds: 3600))
        let meeting = try TaskRecord(metadata: metadata("meeting"), content: TaskContent(title: "Meeting", priority: .p2, estimateSeconds: 5400))
        let urgent = try TaskRecord(metadata: metadata("urgent"), content: TaskContent(title: "Application",
            due: .instant(Instant("2099-01-05T12:00:00Z")), priority: .p1, estimateSeconds: 3600))
        let adminSession = try WorkSessionRecord(metadata: metadata("s-admin"), content: SessionContent(taskId: DomainID("admin"),
            timing: .resolved(startAt: Instant("2099-01-05T09:00:00Z"), endAt: Instant("2099-01-05T10:00:00Z"), timeZoneId: "UTC")))
        let meetingSession = try WorkSessionRecord(metadata: metadata("s-meeting"), content: SessionContent(taskId: DomainID("meeting"),
            timing: .resolved(startAt: Instant("2099-01-05T10:00:00Z"), endAt: Instant("2099-01-05T11:30:00Z"), timeZoneId: "UTC")))
        try await repo.cacheConfirmed([.task(admin), .task(meeting), .task(urgent), .session(adminSession), .session(meetingSession)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let today = try Instant("2099-01-05T09:00:00Z").date
        let tomorrow = try Instant("2099-01-06T09:00:00Z").date
        let windows = [DateInterval(start: today, duration: 10800), DateInterval(start: tomorrow, duration: 10800)]
        let before = try XCTUnwrap(model.snapshot)
        let plan = try MakeTimePlan(snapshot: before, tasks: model.sessionTaskChoices, windows: windows, zone: .gmt, now: fixed.date)
        XCTAssertEqual(plan.shortfall, 30)
        let suggestion = try XCTUnwrap(plan.replanSuggestions.first)
        XCTAssertEqual(suggestion.movingTaskTitle, "Admin")
        XCTAssertEqual(suggestion.blockedTaskTitle, "Application")
        XCTAssertEqual(suggestion.freedMinutes, 60)
        let alt = try XCTUnwrap(suggestion.alternative)
        XCTAssertEqual(alt.start, tomorrow)
        let current = await repo.snapshot()
        XCTAssertEqual(current, before)
        let moved = await model.saveWorkSession(id: suggestion.move.session.id, taskId: suggestion.move.session.taskId,
            start: alt.start, end: alt.end, timeZoneId: "UTC", reviewedRevision: suggestion.move.revision, review: alt.review)
        XCTAssertTrue(moved, model.errorMessage ?? "")
        let replanned = try MakeTimePlan(snapshot: XCTUnwrap(model.snapshot), tasks: model.sessionTaskChoices,
            windows: windows, zone: .gmt, now: fixed.date)
        XCTAssertEqual(replanned.shortfall, 0)
        XCTAssertEqual(replanned.choices.first?.taskID.rawValue, "urgent")
        XCTAssertEqual(replanned.choices.first?.start, today)
        XCTAssertEqual(replanned.choices.first?.end, today.addingTimeInterval(3600))
    }

    func testMoveAlternativeWarnsWhenItCrowdsAnotherDeadline() async throws {
        let repo = InMemoryRepository(binding: binding)
        let misc = try TaskRecord(metadata: metadata("misc"), content: TaskContent(title: "Supplies", estimateSeconds: 3600))
        let urgent = try TaskRecord(metadata: metadata("urgent"), content: TaskContent(title: "Application",
            due: .instant(Instant("2099-01-05T11:00:00Z")), priority: .p1, estimateSeconds: 3600))
        let booked = try WorkSessionRecord(metadata: metadata("s-misc"), content: SessionContent(taskId: DomainID("misc"),
            timing: .resolved(startAt: Instant("2099-01-05T09:00:00Z"), endAt: Instant("2099-01-05T10:00:00Z"), timeZoneId: "UTC")))
        try await repo.cacheConfirmed([.task(misc), .task(urgent), .session(booked)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let snapshot = try XCTUnwrap(model.snapshot)
        let move = try XCTUnwrap(SessionMove(XCTUnwrap(snapshot.scheduleProjection.sessions.first), in: snapshot))
        let start = try Instant("2099-01-05T09:00:00Z").date
        let plan = try MakeTimePlan(snapshot: snapshot, tasks: model.sessionTaskChoices,
            windows: [DateInterval(start: start, duration: 9000)], zone: .gmt, now: fixed.date, move: move)
        XCTAssertEqual(plan.choices.count, 1)
        let choice = try XCTUnwrap(plan.choices.first)
        XCTAssertEqual(choice.start, start.addingTimeInterval(3600))
        XCTAssertTrue(choice.warning?.contains("Application") == true)
        XCTAssertTrue(plan.tradeoffs.first?.contains("Application") == true)
        let extended = try MakeTimePlan(snapshot: snapshot, tasks: model.sessionTaskChoices,
            windows: [DateInterval(start: start, duration: 10800)], zone: .gmt, now: fixed.date, move: move)
        XCTAssertTrue(extended.tradeoffs.isEmpty)
        XCTAssertEqual(extended.choices.count, 2)
        XCTAssertNotNil(extended.choices.first?.warning)
        XCTAssertNil(extended.choices.last?.warning)
        XCTAssertEqual(extended.choices.last?.start, start.addingTimeInterval(7200))
    }

    func testMorningPlanDefaultsToThreeDaysAndProtectsLunch() throws {
        let morning = try Instant("2026-12-14T08:00:00Z").date
        let openings = MakeTimeSheet.defaultOpenings(weekly: false, hasMove: false, now: morning, zone: .gmt)
        XCTAssertEqual(openings.count, 6)
        XCTAssertEqual(openings.first?.start, try Instant("2026-12-14T09:00:00Z").date)
        XCTAssertEqual(openings.first?.end, try Instant("2026-12-14T12:00:00Z").date)
        XCTAssertEqual(openings.last?.end, try Instant("2026-12-16T17:00:00Z").date)
    }

    func testMakeTimeSheetPresetsClampPastHoursAndAvoidCrossingMidnight() throws {
        let afternoon = try Instant("2026-12-13T14:00:00Z").date
        let fullDay = MakeTimeSheet.preset(days: 1, starting: afternoon, now: afternoon, zone: .gmt)
        XCTAssertEqual(fullDay.count, 1)
        XCTAssertEqual(fullDay.first?.start, try Instant("2026-12-13T14:05:00Z").date)
        XCTAssertEqual(fullDay.first?.end, try Instant("2026-12-13T17:00:00Z").date)

        let late = try Instant("2026-12-13T23:00:00Z").date
        let nextDay = MakeTimeSheet.nextOpening(after: MakeTimeSheet.Opening(
            start: try Instant("2026-12-13T22:00:00Z").date, end: late), zone: .gmt)
        XCTAssertEqual(nextDay.start, try Instant("2026-12-14T09:00:00Z").date)
        XCTAssertEqual(nextDay.end, try Instant("2026-12-14T10:00:00Z").date)

        let moveOpenings = MakeTimeSheet.defaultOpenings(weekly: false, hasMove: true, now: afternoon, zone: .gmt)
        XCTAssertGreaterThan(moveOpenings.count, 1)
    }

    func testTwoLocalWritersCannotApproveTheSameOpening() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try SQLiteRepository(databaseURL: url, binding: binding)
        try await first.cacheConfirmed(records())
        let second = try SQLiteRepository(databaseURL: url, binding: binding)
        let a = RepositoryWorkspaceModel(repository: first)
        let b = RepositoryWorkspaceModel(repository: second)
        await a.refresh()
        await b.refresh()
        let start = try Instant("2099-01-05T09:00:00Z").date
        func choice(_ model: RepositoryWorkspaceModel, _ name: String) throws -> MakeTimePlan.Choice {
            let tasks = model.sessionTaskChoices.filter { $0.id.rawValue == name }
            return try XCTUnwrap(MakeTimePlan(snapshot: XCTUnwrap(model.snapshot), tasks: tasks,
                start: start, end: start.addingTimeInterval(3600), zone: .gmt, now: fixed.date).choices.first)
        }
        let left = try choice(a, "apply"), right = try choice(b, "map")
        async let one = a.saveWorkSession(id: nil, taskId: left.taskID, start: left.start, end: left.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: left.review)
        async let two = b.saveWorkSession(id: nil, taskId: right.taskID, start: right.start, end: right.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: right.review)
        let results = await [one, two]
        XCTAssertEqual(results.filter { $0 }.count, 1)
        let final = try await first.snapshot()
        XCTAssertEqual(final.outbox.count, 1)
        XCTAssertEqual(final.scheduleProjection.sessions.count, 1)
        try await second.close()
        try await first.close()
    }

    func testNewOfflineTaskAndApprovedBlockSurviveReopen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let repo = try SQLiteRepository(databaseURL: url, binding: binding)
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let added = await model.add(title: "Offline research", description: "", projectID: nil)
        XCTAssertTrue(added)
        let choice = try XCTUnwrap(preview(model).choices.first)
        XCTAssertNil(choice.review.task.confirmedRevision)
        let saved = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start,
            end: choice.end, timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertTrue(saved, model.errorMessage ?? "")
        try await repo.close()
        let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
        let snapshot = try await reopened.snapshot()
        XCTAssertEqual(snapshot.outbox.map(\.request.action), [.createTask, .createSession])
        XCTAssertEqual(snapshot.scheduleProjection.sessions.first?.taskId, choice.taskID)
        XCTAssertTrue(snapshot.scheduleProjection.deadlines.isEmpty)
        let account = RepositoryWorkspaceModel(repository: reopened, accountWorkspace: true)
        await account.refresh()
        XCTAssertFalse(account.canScheduleSessions)
        XCTAssertFalse(account.sessionTaskChoices.isEmpty)
        try await reopened.close()
    }

    func testFocusShowsWhatLosesTheLastHourAndRespectsAlternativeCapacity() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let start = try Instant("2099-01-05T10:00:00Z").date
        let before = try XCTUnwrap(model.snapshot)
        let focused = model.sessionTaskChoices.filter { $0.id.rawValue == "map" }
        func compare(_ hours: Double) throws -> MakeTimePlan {
            try MakeTimePlan(snapshot: before, tasks: focused,
                windows: [DateInterval(start: start, duration: hours * 3600)], zone: .gmt, now: fixed.date, focused: true)
        }
        let plan = try compare(1)
        XCTAssertEqual(plan.choices.first?.taskID.rawValue, "map")
        XCTAssertEqual(plan.shortfall, 0)
        XCTAssertTrue(plan.tradeoffs.first?.contains("Application needs 60 min. Only 0 min") == true)
        XCTAssertTrue(try compare(2).tradeoffs.isEmpty)
        let after = try await repo.snapshot()
        XCTAssertEqual(before, after)
    }

    func testLocalDeadlinePickerPreservesCivilDatesAndExplicitInstants() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var values = TaskEditorValues()
        let early = try Instant("2026-03-08T04:30:35Z").date
        values.setDeadline(early, kind: "date", in: zone)
        XCTAssertEqual(values.deadline, "2026-03-07")
        XCTAssertEqual(values.deadlineDate(in: zone), try Instant("2026-03-07T17:00:00Z").date)
        values.setDeadline(early, kind: "instant", in: zone)
        XCTAssertEqual(values.deadline, "2026-03-08T04:30:00Z")
        values.deadline = "2026-03-07T23:30:35.125-05:00"
        XCTAssertEqual(values.deadlineDate(in: .gmt), early.addingTimeInterval(0.125))
        XCTAssertEqual(values.deadline, "2026-03-07T23:30:35.125-05:00")
        values.setDeadline(early, kind: "none", in: zone)
        XCTAssertTrue(values.deadline.isEmpty)
    }

    func testEditorAcceptsMinutesAndHoursWithoutRoundingOlderValues() async throws {
        XCTAssertEqual(TaskEffort.seconds("45"), 2700)
        XCTAssertEqual(TaskEffort.seconds(" 1h 30m "), 5400)
        for seconds: Int64 in [1, 59, 60, 1800, 5401, 86_400, 9_007_199_254_740_991] {
            XCTAssertEqual(TaskEffort.seconds(TaskEffort.label(seconds)), seconds)
        }
        for invalid in ["-1", "0", "2h -1m", "1.5", "999999999999999999999h", "1hour", "1 2"] {
            XCTAssertNil(TaskEffort.seconds(invalid))
        }
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        var draft = try XCTUnwrap(model.beginTaskEditor(.init(rawValue: "map")))
        XCTAssertEqual(draft.values.estimate, "1h")
        draft.values.estimate = "1h 15m"
        guard case .saved = await model.saveTaskEditor(draft) else { return XCTFail(model.errorMessage ?? "Save failed") }
        XCTAssertEqual(model.snapshot?.outbox.first?.request.data, ["estimateSeconds": .integer(4500)])
    }

    func testEarlierFutureBookingStillCountsWhenLookingAtTheAfternoon() async throws {
        let repo = InMemoryRepository(binding: binding)
        let morning = try SessionTiming.resolved(startAt: Instant("2099-01-05T09:00:00Z"),
                                                 endAt: Instant("2099-01-05T10:00:00Z"), timeZoneId: "UTC")
        try await repo.cacheConfirmed(records() + [.session(WorkSessionRecord(metadata: metadata("booked"),
            content: SessionContent(taskId: DomainID("apply"), timing: morning)))])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let afternoon = try Instant("2099-01-05T14:00:00Z").date
        let plan = try MakeTimePlan(snapshot: XCTUnwrap(model.snapshot), tasks: model.sessionTaskChoices,
            start: afternoon, end: afternoon.addingTimeInterval(3600), zone: .gmt, now: fixed.date)
        XCTAssertEqual(plan.choices.map(\.taskID.rawValue), ["map"])
        XCTAssertFalse(plan.unplaced.contains { $0.contains("Application") })
    }

    #if os(macOS)
    func testPlanningWindowRendersWithoutWriting() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = NSHostingController(rootView: MakeTimeSheet(model: model))
        window.setContentSize(NSSize(width: 520, height: 600))
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Make time on Mac"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        XCTAssertLessThanOrEqual(view.fittingSize.width, 520)
    }

    func testWorkspaceAgendaAndReplanSheetRenderWithoutWriting() async throws {
        let repo = InMemoryRepository(binding: binding)
        let admin = try TaskRecord(metadata: metadata("admin"), content: TaskContent(title: "Admin", priority: .p4, estimateSeconds: 3600))
        let urgent = try TaskRecord(metadata: metadata("urgent"), content: TaskContent(title: "Application",
            due: .date(DateOnly("2099-01-05")), priority: .p1, estimateSeconds: 3600))
        let booked = try WorkSessionRecord(metadata: metadata("s-admin"), content: SessionContent(taskId: DomainID("admin"),
            timing: .resolved(startAt: Instant("2099-01-05T09:00:00Z"), endAt: Instant("2099-01-05T10:00:00Z"), timeZoneId: "UTC")))
        try await repo.cacheConfirmed([.task(admin), .task(urgent), .session(booked)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let workspaceWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        workspaceWindow.isReleasedWhenClosed = false
        defer { workspaceWindow.close() }
        workspaceWindow.contentViewController = NSHostingController(rootView: RepositoryWorkspaceView(model: model, runID: "trial-render"))
        workspaceWindow.setContentSize(NSSize(width: 820, height: 640))
        workspaceWindow.orderFront(nil)
        try await Task.sleep(for: .milliseconds(250))
        let workspaceView = try XCTUnwrap(workspaceWindow.contentView)
        workspaceView.layoutSubtreeIfNeeded()
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        XCTAssertLessThanOrEqual(workspaceView.fittingSize.width, 820)
    }
    #endif

    func testFocusAllowsExplicitSplitAndShowsWhatRemains() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let snapshot = try XCTUnwrap(model.snapshot)
        let focus = model.sessionTaskChoices.filter { $0.id.rawValue == "map" }
        let start = try Instant("2099-01-05T09:00:00Z").date
        let end = start.addingTimeInterval(1800)
        let whole = try MakeTimePlan(snapshot: snapshot, tasks: focus, start: start, end: end, zone: .gmt, now: fixed.date, focused: true)
        XCTAssertTrue(whole.choices.isEmpty)
        XCTAssertEqual(whole.shortfall, 30)
        let split = try MakeTimePlan(snapshot: snapshot, tasks: focus, start: start, end: end,
                                     zone: .gmt, now: fixed.date, blockLimit: 30, focused: true)
        let choice = try XCTUnwrap(split.choices.first)
        XCTAssertEqual(choice.end, end)
        XCTAssertTrue(choice.reason.contains("30 min left"))
        XCTAssertEqual(split.shortfall, 30)
        XCTAssertTrue(snapshot.outbox.isEmpty)
    }

    func testDisruptedResearchOpeningStillNeedsFifteenMinutesAfterDeferrals() async throws {
        // Use the review's remaining effort in one window. The meeting consumes one hour.
        let repo = InMemoryRepository(binding: binding)
        func ticket(_ name: String, minutes: Int64) throws -> DomainRecord {
            try .task(TaskRecord(metadata: metadata(name), content: TaskContent(title: name,
                due: .instant(Instant("2099-01-05T16:00:00Z")), estimateSeconds: minutes * 60)))
        }
        let interruption = try SessionTiming.resolved(startAt: Instant("2099-01-05T09:00:00Z"),
            endAt: Instant("2099-01-05T10:00:00Z"), timeZoneId: "UTC")
        try await repo.cacheConfirmed([
            ticket("map", minutes: 60), ticket("summary", minutes: 45),
            ticket("recruiting", minutes: 30), ticket("admin", minutes: 15),
            ticket("meeting", minutes: 60),
            .session(WorkSessionRecord(metadata: metadata("fixed"),
                content: SessionContent(taskId: DomainID("meeting"), timing: interruption)))
        ])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let before = try XCTUnwrap(model.snapshot)
        let start = try Instant("2099-01-05T09:00:00Z").date
        var selection = PlanningSelection()
        func preview(minutes: Double) throws -> MakeTimePlan {
            try MakeTimePlan(snapshot: before, tasks: selection.candidates(in: model.sessionTaskChoices),
                             start: start, end: start.addingTimeInterval(minutes * 60), zone: .gmt, now: fixed.date)
        }
        let disrupted = try preview(minutes: 150)
        XCTAssertEqual(disrupted.freeMinutes, 90)
        XCTAssertEqual(disrupted.shortfall, 60)
        selection.excluded = try [DomainID("recruiting"), DomainID("admin"), DomainID("meeting")]
        let narrowed = try preview(minutes: 150)
        XCTAssertEqual(narrowed.shortfall, 15)
        XCTAssertEqual(narrowed.freeMinutes, 90, "Excluding a task cannot free a confirmed booking")
        let extended = try preview(minutes: 180)
        XCTAssertEqual(extended.shortfall, 0)
        XCTAssertEqual(extended.proposedMinutes, 105)
        XCTAssertEqual(extended.freeMinutes - extended.proposedMinutes, 15)
        let after = await repo.snapshot()
        XCTAssertEqual(after, before)
    }

    func testDraftIsReadOnlyThenOneAdjustedBlockSurvivesReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.sqlite")
        let repo = try SQLiteRepository(databaseURL: url, binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let before = try await repo.snapshot()
        let plan = try preview(model)
        XCTAssertEqual(plan.choices.map(\.taskID.rawValue), ["apply", "map"])
        XCTAssertEqual(plan.freeMinutes, 120)
        XCTAssertEqual(plan.proposedMinutes, 120)
        XCTAssertTrue(plan.unplaced.contains { $0.contains("30 min assumed") })
        let afterPreview = try await repo.snapshot()
        XCTAssertEqual(before, afterPreview)
        let choice = try XCTUnwrap(plan.choices.first)
        let saved = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start,
            end: choice.end.addingTimeInterval(-1800), timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertTrue(saved, model.errorMessage ?? "")
        let next = try preview(model)
        XCTAssertEqual(next.choices.first?.start, choice.start.addingTimeInterval(1800))
        XCTAssertEqual(next.choices.first?.end, choice.end)
        try await repo.close()
        let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
        let stored = try await reopened.snapshot()
        XCTAssertEqual(stored.outbox.map { $0.request.action }, [.createSession])
        XCTAssertEqual(stored.scheduleProjection.sessions.count, 1)
        XCTAssertEqual(stored.scheduleProjection.deadlines.map(\.taskId), before.scheduleProjection.deadlines.map(\.taskId))
        XCTAssertEqual(stored.scheduleProjection.deadlines.map(\.due), before.scheduleProjection.deadlines.map(\.due))
        XCTAssertEqual(stored.scheduleProjection.deadlines.first?.pendingState, .pending)
        try await reopened.close()
    }

    func testNewBookingOnAnotherTaskInvalidatesReviewWithoutWriting() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let choice = try XCTUnwrap(preview(model).choices.first)
        let timing = try SessionTiming.resolved(startAt: Instant("2099-01-05T09:30:00Z"),
                                                endAt: Instant("2099-01-05T10:30:00Z"), timeZoneId: "UTC")
        try await repo.cacheConfirmed([.session(WorkSessionRecord(metadata: metadata("new"),
            content: SessionContent(taskId: DomainID("misc"), timing: timing)))])
        let saved = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start, end: choice.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertFalse(saved)
        XCTAssertTrue(model.errorMessage?.contains("occupies") == true)
        XCTAssertEqual(model.snapshot?.outbox.count, 0)
        XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.count, 1)
    }

    func testLateOrStaleReviewDoesNotWrite() async throws {
        let repo = InMemoryRepository(binding: binding)
        try await repo.cacheConfirmed(records())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let choice = try XCTUnwrap(preview(model, hours: 1).choices.first)
        let snapshot = try XCTUnwrap(model.snapshot)
        XCTAssertThrowsError(try choice.review.validate(in: snapshot, start: choice.start,
            end: choice.end.addingTimeInterval(60), now: fixed.date))
        XCTAssertThrowsError(try choice.review.validate(in: snapshot, start: choice.start,
            end: choice.end, now: choice.start.addingTimeInterval(1)))
        try await repo.cacheConfirmed([.task(TaskRecord(metadata: metadata("apply", revision: 2),
            content: TaskContent(title: "Changed deadline", due: .date(DateOnly("2099-01-04")))))])
        let saved = await model.saveWorkSession(id: nil, taskId: choice.taskID, start: choice.start, end: choice.end,
            timeZoneId: "UTC", reviewedRevision: nil, review: choice.review)
        XCTAssertFalse(saved)
        XCTAssertEqual(model.snapshot?.outbox.count, 0)
    }

    func testUnfocusedBacklogAndOverdueStaySeparateFromDeadlineShortfall() async throws {
        let repo = InMemoryRepository(binding: binding)
        let overdue = try TaskRecord(metadata: metadata("overdue"), content: TaskContent(
            title: "Already due", due: .date(DateOnly("2026-11-30")), estimateSeconds: 1800))
        let backlog = try TaskRecord(metadata: metadata("backlog"), content: TaskContent(
            title: "Later backlog", due: .date(DateOnly("2099-01-20")), estimateSeconds: 7200))
        let unknown = try TaskRecord(metadata: metadata("unknown"), content: TaskContent(
            title: "No estimate yet", due: .date(DateOnly("2099-01-06")), estimateSeconds: nil))
        try await repo.cacheConfirmed([.task(overdue), .task(backlog), .task(unknown)])
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let snapshot = try XCTUnwrap(model.snapshot)
        let start = try Instant("2099-01-05T09:00:00Z").date
        let window = DateInterval(start: start, duration: 3600)

        let singleBacklog = model.sessionTaskChoices.filter { $0.id.rawValue == "backlog" }
        let unfocusedSingle = try MakeTimePlan(snapshot: snapshot, tasks: singleBacklog, windows: [window],
                                               zone: .gmt, now: fixed.date, focused: false)
        XCTAssertEqual(unfocusedSingle.shortfall, 0, "tasks.count == 1 without focus must not infer a deadline shortfall")
        XCTAssertEqual(unfocusedSingle.backlogMinutes, 60)

        let focusedSingle = try MakeTimePlan(snapshot: snapshot, tasks: singleBacklog, windows: [window],
                                             zone: .gmt, now: fixed.date, focused: true)
        XCTAssertEqual(focusedSingle.shortfall, 60)
        XCTAssertEqual(focusedSingle.backlogMinutes, 0)

        let all = try MakeTimePlan(snapshot: snapshot, tasks: model.sessionTaskChoices, windows: [window],
                                   zone: .gmt, now: fixed.date, focused: false)
        XCTAssertEqual(all.shortfall, 0)
        XCTAssertEqual(all.overdueCount, 1)
        XCTAssertEqual(all.unknownEstimateCount, 1)
        XCTAssertGreaterThan(all.backlogMinutes, 0)
    }

    func testConflictServerValuesUnwrapsRecordAndDistinguishesNullFromUnavailable() throws {
        let record = DomainRecord.task(try TaskRecord(metadata: metadata("conflict-task"),
                                                      content: TaskContent(title: "Server title", due: nil)))
        let decoded = RepositoryWorkspaceModel.conflictServerValues(for: record,
                                                                    fields: ["title", "due", "nonexistentKey"])
        XCTAssertEqual(decoded["title"], .value(.string("Server title")))
        XCTAssertEqual(decoded["due"], .value(.null))
        XCTAssertEqual(decoded["nonexistentKey"], .unavailable)
    }
}
