import Foundation
import Testing
import GRDB
@testable import NextDomain
@testable import NextStorage

@Suite("Multi-Session and Scheduling Tests")
struct MultiSessionSchedulingTests {
    private let binding = WorkspaceBinding(subject: UUID(), workspaceId: try! DomainID("ws-test"))
    private let now = try! Instant("2026-11-10T12:00:00Z")

    private func makeDatabaseURL() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        return tempDir.appendingPathComponent("test.sqlite")
    }

    @Test("AC1: One task supports multiple distinct work sessions")
    func oneTaskSupportsMultipleSessions() async throws {
        let dbURL = try makeDatabaseURL()
        let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

        let taskId = try DomainID("task-multi-session")
        let taskRecord = TaskRecord(
            metadata: RecordMetadata(
                id: taskId,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: TaskContent(
                title: "Research Deep Architecture",
                descriptionMarkdown: "Notes",
                sortKey: "ui1:0001",
                due: .date(try DateOnly("2026-11-20"))
            )
        )

        let s1Id = try DomainID("session-morning")
        let s1Timing = SessionTiming.resolved(
            startAt: try Instant("2026-11-12T09:00:00Z"),
            endAt: try Instant("2026-11-12T10:30:00Z"),
            timeZoneId: "UTC"
        )
        let s1Record = WorkSessionRecord(
            metadata: RecordMetadata(
                id: s1Id,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: SessionContent(
                taskId: taskId,
                timing: s1Timing
            )
        )

        let s2Id = try DomainID("session-afternoon")
        let s2Timing = SessionTiming.resolved(
            startAt: try Instant("2026-11-12T14:00:00Z"),
            endAt: try Instant("2026-11-12T16:00:00Z"),
            timeZoneId: "UTC"
        )
        let s2Record = WorkSessionRecord(
            metadata: RecordMetadata(
                id: s2Id,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: SessionContent(
                taskId: taskId,
                timing: s2Timing
            )
        )

        try await repo.cacheConfirmed([.task(taskRecord), .session(s1Record), .session(s2Record)])

        // Verify schedule projection
        let snapshot = try await repo.snapshot()
        let schedule = snapshot.scheduleProjection

        #expect(schedule.deadlines.count == 1)
        #expect(schedule.deadlines[0].taskId == taskId)
        let expectedDue = DueValue.date(try DateOnly("2026-11-20"))
        #expect(schedule.deadlines[0].due == expectedDue)

        #expect(schedule.sessions.count == 2)
        let sessionTaskIds = schedule.sessions.map { $0.taskId }
        #expect(sessionTaskIds == [taskId, taskId])

        let sessionIds = Set(schedule.sessions.map { $0.id })
        #expect(sessionIds == [s1Id, s2Id])
    }

    @Test("AC2: Moving or deleting a session never changes the task deadline")
    func movingSessionNeverChangesDeadline() async throws {
        let dbURL = try makeDatabaseURL()
        let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

        let taskId = try DomainID("task-decoupled")
        let deadline = DueValue.date(try DateOnly("2026-11-20"))
        let taskRecord = TaskRecord(
            metadata: RecordMetadata(
                id: taskId,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: TaskContent(
                title: "Important Milestone",
                due: deadline
            )
        )

        let s1Id = try DomainID("session-1")
        let initialTiming = SessionTiming.resolved(
            startAt: try Instant("2026-11-12T09:00:00Z"),
            endAt: try Instant("2026-11-12T10:00:00Z"),
            timeZoneId: "UTC"
        )
        let s1Record = WorkSessionRecord(
            metadata: RecordMetadata(
                id: s1Id,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: SessionContent(
                taskId: taskId,
                timing: initialTiming
            )
        )

        let s2Id = try DomainID("session-2")
        let s2Timing = SessionTiming.resolved(
            startAt: try Instant("2026-11-13T14:00:00Z"),
            endAt: try Instant("2026-11-13T15:00:00Z"),
            timeZoneId: "UTC"
        )
        let s2Record = WorkSessionRecord(
            metadata: RecordMetadata(
                id: s2Id,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: SessionContent(
                taskId: taskId,
                timing: s2Timing
            )
        )

        try await repo.cacheConfirmed([.task(taskRecord), .session(s1Record), .session(s2Record)])

        // Move session 1 to next week (2026-11-18 11:00 - 12:30)
        let movedTiming = SessionTiming.resolved(
            startAt: try Instant("2026-11-18T11:00:00Z"),
            endAt: try Instant("2026-11-18T12:30:00Z"),
            timeZoneId: "UTC"
        )
        _ = try await repo.updateSession(
            sessionId: s1Id,
            timing: movedTiming,
            entryId: try DomainID("entry-s1-move"),
            createdAt: now
        )

        // Verify: session timing moved, but task deadline is invariant!
        var snapshot = try await repo.snapshot()
        var task = try #require(snapshot.taskProjections.first { $0.id == taskId })
        #expect(task.content.due == deadline)

        let session1 = try #require(snapshot.scheduleProjection.sessions.first { $0.id == s1Id })
        #expect(session1.timing == movedTiming)

        // Confirm session 1 update
        let updatedS1 = WorkSessionRecord(
            metadata: RecordMetadata(
                id: s1Id,
                workspaceId: binding.workspaceId,
                revision: 2,
                createdAt: now,
                updatedAt: now
            ),
            content: SessionContent(
                taskId: taskId,
                timing: movedTiming
            )
        )
        try await repo.acknowledgeOutboxReceipt(
            entryId: try DomainID("entry-s1-move"),
            receipt: MutationReceipt(
                receiptId: try DomainID("rcpt-1"),
                mutationId: try DomainID("entry-s1-move"),
                entityId: s1Id,
                action: .updateSession,
                beforeRevision: 1,
                afterRevision: 2,
                sequence: 10
            ),
            confirmedRecord: .session(updatedS1)
        )

        // Delete session 2
        _ = try await repo.deleteSession(
            sessionId: s2Id,
            entryId: try DomainID("entry-s2-del"),
            createdAt: now
        )

        snapshot = try await repo.snapshot()
        task = try #require(snapshot.taskProjections.first { $0.id == taskId })
        #expect(task.content.due == deadline)

        // Session 2 is deleted from schedule, session 1 remains
        #expect(snapshot.scheduleProjection.sessions.count == 1)
        #expect(snapshot.scheduleProjection.sessions[0].id == s1Id)
    }

    @Test("AC3: Recurring completion creates exactly one next occurrence")
    func recurringCompletionCreatesExactlyOneNextOccurrence() async throws {
        let dbURL = try makeDatabaseURL()
        let repo = try SQLiteRepository(databaseURL: dbURL, binding: binding)

        let taskId = try DomainID("recurring-task-orig")
        let originalDue = DueValue.date(try DateOnly("2026-11-10"))
        let recurrence = RecurrenceMembership.legacyUnlinked(
            frequency: .weekly,
            anchor: .scheduled,
            timeZoneId: "UTC"
        )

        let taskRecord = TaskRecord(
            metadata: RecordMetadata(
                id: taskId,
                workspaceId: binding.workspaceId,
                revision: 1,
                createdAt: now,
                updatedAt: now
            ),
            content: TaskContent(
                title: "Team Weekly Sync",
                descriptionMarkdown: "Agenda items",
                sortKey: "ui1:0001",
                status: .open,
                due: originalDue,
                priority: .p2,
                recurrence: recurrence
            )
        )
        try await repo.cacheConfirmed([.task(taskRecord)])

        let nextTaskId = try DomainID("recurring-task-occ2")
        let completedAt = try Instant("2026-11-10T15:30:00Z")

        let result = try await repo.completeRecurringTask(
            taskId: taskId,
            completedAt: completedAt,
            nextTaskId: nextTaskId,
            ruleParameters: nil,
            completeEntryId: try DomainID("entry-comp-1"),
            createEntryId: try DomainID("entry-occ-1"),
            createdAt: completedAt
        )

        #expect(result.nextDue == .date(try DateOnly("2026-11-17")))

        let snapshot = try await repo.snapshot()

        // 1. Original task is completed
        let orig = try #require(snapshot.entities.first { $0.id == taskId })
        guard case let .task(origContent) = orig.visibleContent else {
            Issue.record("Expected task")
            return
        }
        #expect(origContent.status == .completed)

        // 2. Exactly one next occurrence exists
        let occ = try #require(snapshot.entities.first { $0.id == nextTaskId })
        guard case let .task(occContent) = occ.visibleContent else {
            Issue.record("Expected task occurrence")
            return
        }
        #expect(occContent.status == .open)
        #expect(occContent.title == "Team Weekly Sync")
        #expect(occContent.descriptionMarkdown == "Agenda items")
        #expect(occContent.priority == .p2)
        #expect(occContent.due == .date(try DateOnly("2026-11-17")))
        #expect(occContent.recurrence == recurrence)

        // Reopen database from disk and verify persistence
        try await repo.close()
        let reopenedRepo = try SQLiteRepository(databaseURL: dbURL, binding: binding)
        let reopenedSnapshot = try await reopenedRepo.snapshot()

        let reopenedOrig = try #require(reopenedSnapshot.entities.first { $0.id == taskId })
        guard case let .task(reopenedOrigContent) = reopenedOrig.visibleContent else {
            Issue.record("Expected task")
            return
        }
        #expect(reopenedOrigContent.status == .completed)

        let reopenedOcc = try #require(reopenedSnapshot.entities.first { $0.id == nextTaskId })
        guard case let .task(reopenedOccContent) = reopenedOcc.visibleContent else {
            Issue.record("Expected task occurrence")
            return
        }
        #expect(reopenedOccContent.status == .open)
        #expect(reopenedOccContent.due == .date(try DateOnly("2026-11-17")))
    }

    @Test("Scheduling Constraint Solver V2 prioritizes by deadline and fits into availability")
    func solverPrioritizesDeadlineAndFitsAvailability() throws {
        let taskLowWithUrgentDeadline = TaskProjection(
            id: try DomainID("t-urgent"),
            content: try TaskContent(json: [
                "title": .string("Urgent low-priority task"),
                "descriptionMarkdown": .string(""),
                "sortKey": .string("ui1:0001"),
                "projectId": .null,
                "parentId": .null,
                "status": .string("open"),
                "completedAt": .null,
                "due": .object(DueValue.date(try DateOnly("2026-08-03")).json),
                "priority": .string("P4"),
                "estimateSeconds": .integer(1800), // 30 min
                "spentSeconds": .null,
                "tags": .array([]),
                "links": .array([]),
                "recurrence": .null
            ]),
            confirmedRevision: 1,
            localVersion: 1,
            pendingState: nil,
            localActionStatus: nil,
            importProvenance: nil
        )

        let taskP1WithoutDeadline = TaskProjection(
            id: try DomainID("t-p1"),
            content: try TaskContent(json: [
                "title": .string("High priority big task"),
                "descriptionMarkdown": .string(""),
                "sortKey": .string("ui1:0002"),
                "projectId": .null,
                "parentId": .null,
                "status": .string("open"),
                "completedAt": .null,
                "due": .null,
                "priority": .string("P1"),
                "estimateSeconds": .integer(3600), // 1 hour
                "spentSeconds": .null,
                "tags": .array([]),
                "links": .array([]),
                "recurrence": .null
            ]),
            confirmedRevision: 1,
            localVersion: 1,
            pendingState: nil,
            localActionStatus: nil,
            importProvenance: nil
        )

        let targetDates = [try DateOnly("2026-08-03")] // Monday
        let availability = AvailabilitySchedule(
            workStartMinute: 9 * 60,  // 09:00
            workEndMinute: 17 * 60,   // 17:00
            lunchStartMinute: 12 * 60, // 12:00
            lunchEndMinute: 13 * 60,   // 13:00
            activeWeekdayIndexes: [2, 3, 4, 5, 6],
            defaultTimeZoneIdentifier: "UTC"
        )

        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(
            tasks: [taskP1WithoutDeadline, taskLowWithUrgentDeadline],
            existingSessions: [],
            targetDates: targetDates,
            availability: availability
        )

        #expect(proposals.count == 2)

        // 1. Task with earlier deadline should be scheduled FIRST (09:00 - 09:30)
        #expect(proposals[0].taskId == taskLowWithUrgentDeadline.id)
        #expect(proposals[0].startMinute == 540) // 09:00
        #expect(proposals[0].endMinute == 570)   // 09:30

        // 2. High priority task scheduled immediately after (09:30 - 10:30)
        #expect(proposals[1].taskId == taskP1WithoutDeadline.id)
        #expect(proposals[1].startMinute == 570) // 09:30
        #expect(proposals[1].endMinute == 630)   // 10:30

        // Validate conflicts: all proposals should be valid
        let conflicts = SchedulingConflictValidatorV2.validate(
            proposals: proposals,
            existingSessions: [],
            availability: availability
        )
        #expect(conflicts.isEmpty)
    }

    @Test("Scheduling Conflict Validator detects inactive days and lunch conflicts")
    func validatorDetectsConflicts() throws {
        let availability = AvailabilitySchedule(
            workStartMinute: 9 * 60,
            workEndMinute: 17 * 60,
            lunchStartMinute: 12 * 60,
            lunchEndMinute: 13 * 60,
            activeWeekdayIndexes: [2, 3, 4, 5, 6], // Mon-Fri
            defaultTimeZoneIdentifier: "UTC"
        )

        // Proposal on Sunday (inactive day)
        let sundayDate = try DateOnly("2026-08-02")
        let sundayProposal = SessionPlacementProposal(
            taskId: try DomainID("t1"),
            taskTitle: "Sunday task",
            date: sundayDate,
            startMinute: 600,
            endMinute: 660,
            timing: .resolved(startAt: try Instant("2026-08-02T10:00:00Z"), endAt: try Instant("2026-08-02T11:00:00Z"), timeZoneId: "UTC")
        )

        let sundayConflicts = SchedulingConflictValidatorV2.validate(
            proposals: [sundayProposal],
            existingSessions: [],
            availability: availability
        )
        #expect(sundayConflicts.count == 1)
        #expect(sundayConflicts[0].reason == .inactiveDay)

        // Proposal during lunch (12:30 - 13:30)
        let mondayDate = try DateOnly("2026-08-03")
        let lunchProposal = SessionPlacementProposal(
            taskId: try DomainID("t2"),
            taskTitle: "Lunch task",
            date: mondayDate,
            startMinute: 750, // 12:30
            endMinute: 810,   // 13:30
            timing: .resolved(startAt: try Instant("2026-08-03T12:30:00Z"), endAt: try Instant("2026-08-03T13:30:00Z"), timeZoneId: "UTC")
        )

        let lunchConflicts = SchedulingConflictValidatorV2.validate(
            proposals: [lunchProposal],
            existingSessions: [],
            availability: availability
        )
        #expect(lunchConflicts.count == 1)
        #expect(lunchConflicts[0].reason == .busyOrProtectedTime)
    }
}
