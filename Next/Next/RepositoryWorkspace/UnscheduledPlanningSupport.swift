import Foundation
import NextDomain

/// Lightweight presentation & planning item for the pop-up Unscheduled tray and Project Task rail.
struct UnscheduledTaskItem: Identifiable, Equatable {
    let task: TaskProjection
    let project: ProjectProjection?
    let remainingMinutes: Int
    let estimatedMinutes: Int?
    let bookedMinutes: Int
    let isOverdue: Bool
    let dueSortKey: Date?
    let metadataText: String

    var id: DomainID { task.id }

    var isScheduled: Bool {
        if let estimatedMinutes, estimatedMinutes > 0 {
            return remainingMinutes == 0 && bookedMinutes > 0
        }
        return bookedMinutes > 0
    }
}

struct UnscheduledPlacementChoice {
    let taskID: DomainID
    let start: Date
    let end: Date
    let review: MakeTimeReview?
    let requiresDeadlineConfirmation: Bool
}

/// Pure domain helpers powering Unscheduled eligibility (1:N), drag-drop sizing,
/// 1-tap conflict-free Place, and Week/Project/Today Auto-plan previews.
enum UnscheduledPlanningSupport {
    static func unscheduledItems(
        in snapshot: RepositorySnapshot,
        projectID: DomainID? = nil,
        now: Date,
        zone: TimeZone,
        cutoff: Date = .distantFuture
    ) -> [UnscheduledTaskItem] {
        let projection = snapshot.taskAndScheduleProjections()
        let bookings = PlanningBookings(sessions: projection.schedule.sessions, now: now)
        let projectsByID = Dictionary(uniqueKeysWithValues: snapshot.projectProjections.map { ($0.id, $0) })
        let todayStart = (try? PlanningDay(containing: now, timeZone: zone))?.interval.start ?? now
        let bookedTaskIDs = Set(projection.schedule.sessions.map(\.taskId))

        let candidates: [UnscheduledTaskItem] = projection.tasks.compactMap { (task: TaskProjection) -> UnscheduledTaskItem? in
            guard task.content.status == .open else { return nil }
            if let projectID, task.content.projectId != projectID { return nil }

            let unallocated = bookings.unallocatedSeconds(for: task, before: cutoff)
            let remainingMinutes = unallocated.map { max(0, Int(ceil($0 / 60.0))) } ?? 0
            let estMinutes = task.content.estimateSeconds.map { max(1, Int((Double($0) / 60.0).rounded())) }
            let bookedMinutes = max(0, Int((bookings.bookedSeconds(for: task.id, before: cutoff) / 60.0).rounded()))
            let hasSessions = bookedTaskIDs.contains(task.id)

            // Include if estimated work still needs placement OR unestimated open task with 0 sessions
            let isEligible = remainingMinutes > 0 || (estMinutes == nil && !hasSessions)
            guard isEligible else { return nil }

            let dueSortKey = deadlineDate(for: task.content.due, zone: zone)
            let overdue = isOverdue(task.content.due, todayStart: todayStart, now: now, zone: zone)
            let metadataText = cleanMetadata(
                remainingMinutes: remainingMinutes,
                estimatedMinutes: estMinutes,
                bookedMinutes: bookedMinutes,
                due: task.content.due,
                zone: zone
            )

            return UnscheduledTaskItem(
                task: task,
                project: task.content.projectId.flatMap { projectsByID[$0] },
                remainingMinutes: remainingMinutes,
                estimatedMinutes: estMinutes,
                bookedMinutes: bookedMinutes,
                isOverdue: overdue,
                dueSortKey: dueSortKey,
                metadataText: metadataText
            )
        }

        return candidates.sorted { lhs, rhs in
            if lhs.isOverdue != rhs.isOverdue { return lhs.isOverdue && !rhs.isOverdue }
            switch (lhs.dueSortKey, rhs.dueSortKey) {
            case let (a?, b?) where a != b:
                return a < b
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            if (lhs.remainingMinutes > 0) != (rhs.remainingMinutes > 0) {
                return lhs.remainingMinutes > rhs.remainingMinutes
            }
            if lhs.task.content.sortKey != rhs.task.content.sortKey {
                return lhs.task.content.sortKey < rhs.task.content.sortKey
            }
            if lhs.task.content.title != rhs.task.content.title {
                return lhs.task.content.title.localizedCaseInsensitiveCompare(rhs.task.content.title) == .orderedAscending
            }
            return lhs.task.id < rhs.task.id
        }
    }

    static func defaultDropDurationMinutes(
        for task: TaskProjection,
        in snapshot: RepositorySnapshot,
        now: Date,
        cutoff: Date = .distantFuture
    ) -> Int {
        let projection = snapshot.taskAndScheduleProjections()
        let bookings = PlanningBookings(sessions: projection.schedule.sessions, now: now)
        let remaining = bookings.unallocatedSeconds(for: task, before: cutoff).map { max(0, Int(ceil($0 / 60.0))) } ?? 0
        let rawMinutes: Int
        if remaining > 0 {
            rawMinutes = remaining
        } else if let est = task.content.estimateSeconds, est > 0 {
            rawMinutes = Int((Double(est) / 60.0).rounded())
        } else {
            rawMinutes = 30
        }
        let snapped = ((rawMinutes + 14) / 15) * 15
        return min(max(15, snapped), 60)
    }

    static func planningWindows(
        for days: [PlanningDay],
        zone: TimeZone,
        preferences: WorkspacePlanningPreferences?,
        now: Date
    ) -> [DateInterval] {
        guard let first = days.first, let last = days.last else { return [] }
        let rounded = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300.0).rounded(.up) * 300.0)
        let minStart = max(first.interval.start, rounded)
        let maxEnd = last.interval.end
        guard maxEnd > minStart else { return [] }

        if let preferences {
            let openings = preferences.openings(days: days.count, starting: first.interval.start, noEarlierThan: minStart)
            return openings.compactMap { opening in
                let s = max(opening.start, minStart)
                let e = min(opening.end, maxEnd)
                return e > s ? DateInterval(start: s, end: e) : nil
            }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return days.flatMap { day -> [DateInterval] in
            [(9, 12), (13, 17)].compactMap { lower, upper in
                guard let a = day.instant(at: lower * 60),
                      let b = day.instant(at: upper * 60) else { return nil }
                let s = max(a, minStart)
                let e = min(b, maxEnd)
                return e > s ? DateInterval(start: s, end: e) : nil
            }
        }
    }

    static func isTaskScheduled(_ task: TaskProjection, sessions: [SessionProjection], now: Date) -> Bool {
        let bookings = PlanningBookings(sessions: sessions, now: now)
        let bookedMinutes = max(0, Int((bookings.bookedSeconds(for: task.id, before: .distantFuture) / 60.0).rounded()))
        if let estimate = task.content.estimateSeconds, estimate > 0 {
            let remaining = bookings.unallocatedSeconds(for: task, before: .distantFuture).map { max(0, Int(ceil($0 / 60.0))) } ?? 0
            return remaining == 0 && bookedMinutes > 0
        }
        return bookedMinutes > 0
    }

    static func canSchedule(
        _ task: TaskProjection,
        in snapshot: RepositorySnapshot,
        bookings: PlanningBookings
    ) -> Bool {
        guard task.content.status == .open,
              task.importProvenance == nil,
              task.localActionStatus == nil,
              snapshot.entity(task.id) != nil,
              bookings.disputedSeconds(for: task.id) == 0 else {
            return false
        }
        let hasUnresolvedBooking = snapshot.scheduleProjection.sessions.contains { session in
            guard session.taskId == task.id else { return false }
            if case .legacyLocalUnresolved = session.timing { return true }
            return false
        }
        guard !hasUnresolvedBooking else { return false }
        let taskWrites = snapshot.outbox.filter { $0.request.entityId == task.id }
        if task.confirmedRevision == nil {
            guard taskWrites.count == 1,
                  let create = taskWrites.first,
                  create.request.action == .createTask,
                  create.state == .pending else {
                return false
            }
        } else if snapshot.entity(task.id)?.draft != nil || !taskWrites.isEmpty {
            return false
        }
        if let projectID = task.content.projectId,
           snapshot.outbox.contains(where: { $0.request.entityId == projectID && ($0.state == .conflict || $0.state == .permissionRequired) }) {
            return false
        }
        return true
    }

    static func deadlineCutoff(
        for task: TaskProjection,
        in snapshot: RepositorySnapshot,
        zone: TimeZone
    ) -> Date? {
        let projectTarget = task.content.projectId.flatMap { pid in
            snapshot.projectProjections.first(where: { $0.id == pid })?.content.planning?.target
        }
        return try? SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: projectTarget, in: zone)
    }

    static func autoPlanPreviews(
        in snapshot: RepositorySnapshot,
        tasks: [TaskProjection],
        days: [PlanningDay],
        zone: TimeZone,
        preferences: WorkspacePlanningPreferences?,
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool = false,
        now: Date,
        splitWork: Bool = true,
        blockLimit: Int? = 60
    ) -> [MakeTimePreviewBlock] {
        let windows = planningWindows(for: days, zone: zone, preferences: preferences, now: now)
        guard !windows.isEmpty, !tasks.isEmpty else { return [] }
        let bookings = PlanningBookings(sessions: snapshot.scheduleProjection.sessions, now: now)
        let eligibleTasks = tasks.filter { canSchedule($0, in: snapshot, bookings: bookings) }
        guard !eligibleTasks.isEmpty else { return [] }

        let externalBusy = externalEvents.map { DateInterval(start: $0.start, end: $0.end) }
        let tasksByID = Dictionary(uniqueKeysWithValues: snapshot.taskAndScheduleProjections().tasks.map { ($0.id, $0) })

        var previews: [MakeTimePreviewBlock] = []
        var reservedBusy = externalBusy
        var placedTaskIDs = Set<DomainID>()

        if let plan = try? MakeTimePlan(
            snapshot: snapshot,
            tasks: eligibleTasks,
            windows: windows,
            zone: zone,
            now: now,
            blockLimit: blockLimit,
            splitWork: splitWork,
            focused: eligibleTasks.count == 1,
            move: nil,
            externalBusy: externalBusy,
            checkedCalendar: calendarChecked,
            protectedBreak: preferences?.protectedBreak
        ) {
            for choice in plan.choices {
                guard let task = tasksByID[choice.taskID] else { continue }
                placedTaskIDs.insert(task.id)
                reservedBusy.append(DateInterval(start: choice.start, end: choice.end))
                let cutoff = deadlineCutoff(for: task, in: snapshot, zone: zone)
                previews.append(MakeTimePreviewBlock(
                    taskID: task.id,
                    title: task.content.title,
                    projectID: task.content.projectId,
                    start: choice.start,
                    end: choice.end,
                    review: choice.review,
                    endsAfterDeadline: cutoff.map { choice.end > $0 } ?? false
                ))
            }
        }

        // Overdue / undated / unplaced fallback: enforce same eligibility & calendar checks and flag deadline overrun explicitly
        let allSessions = snapshot.scheduleProjection.sessions
        for task in eligibleTasks where !placedTaskIDs.contains(task.id) && previews.count < 8 {
            let desiredMinutes = min(blockLimit ?? 60, defaultDropDurationMinutes(for: task, in: snapshot, now: now))
            guard let slot = nextAvailableGap(
                desiredMinutes: desiredMinutes,
                days: days,
                windows: windows,
                sessions: allSessions,
                externalBusy: reservedBusy,
                preferences: preferences,
                zone: zone
            ) else { continue }
            reservedBusy.append(slot)
            placedTaskIDs.insert(task.id)
            let cutoff = deadlineCutoff(for: task, in: snapshot, zone: zone)
            let overrun = cutoff.map { slot.end > $0 } ?? false
            previews.append(MakeTimePreviewBlock(
                taskID: task.id,
                title: task.content.title,
                projectID: task.content.projectId,
                start: slot.start,
                end: slot.end,
                review: nil,
                endsAfterDeadline: overrun
            ))
        }
        return previews
    }

    static func singlePlacementChoice(
        for task: TaskProjection,
        in snapshot: RepositorySnapshot,
        days: [PlanningDay],
        zone: TimeZone,
        preferences: WorkspacePlanningPreferences?,
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool = false,
        now: Date
    ) -> UnscheduledPlacementChoice? {
        let bookings = PlanningBookings(sessions: snapshot.scheduleProjection.sessions, now: now)
        guard canSchedule(task, in: snapshot, bookings: bookings) else { return nil }
        let windows = planningWindows(for: days, zone: zone, preferences: preferences, now: now)
        guard !windows.isEmpty else { return nil }
        let externalBusy = externalEvents.map { DateInterval(start: $0.start, end: $0.end) }
        let desiredMinutes = defaultDropDurationMinutes(for: task, in: snapshot, now: now)

        if let plan = try? MakeTimePlan(
            snapshot: snapshot,
            tasks: [task],
            windows: windows,
            zone: zone,
            now: now,
            blockLimit: desiredMinutes,
            splitWork: false,
            focused: true,
            move: nil,
            externalBusy: externalBusy,
            checkedCalendar: calendarChecked,
            protectedBreak: preferences?.protectedBreak
        ), let choice = plan.choices.first {
            let cutoff = deadlineCutoff(for: task, in: snapshot, zone: zone)
            return UnscheduledPlacementChoice(
                taskID: choice.taskID,
                start: choice.start,
                end: choice.end,
                review: choice.review,
                requiresDeadlineConfirmation: cutoff.map { choice.end > $0 } ?? false
            )
        }

        guard let slot = nextAvailableGap(
            desiredMinutes: desiredMinutes,
            days: days,
            windows: windows,
            sessions: snapshot.scheduleProjection.sessions,
            externalBusy: externalBusy,
            preferences: preferences,
            zone: zone
        ) else {
            return nil
        }
        let cutoff = deadlineCutoff(for: task, in: snapshot, zone: zone)
        return UnscheduledPlacementChoice(
            taskID: task.id,
            start: slot.start,
            end: slot.end,
            review: nil,
            requiresDeadlineConfirmation: cutoff.map { slot.end > $0 } ?? false
        )
    }

    private static func nextAvailableGap(
        desiredMinutes: Int,
        days: [PlanningDay],
        windows: [DateInterval],
        sessions: [SessionProjection],
        externalBusy: [DateInterval],
        preferences: WorkspacePlanningPreferences?,
        zone: TimeZone
    ) -> DateInterval? {
        let schedule = AvailabilitySchedule(
            workStartMinute: 0,
            workEndMinute: 1440,
            lunchStartMinute: preferences?.protectedBreak?.start,
            lunchEndMinute: preferences?.protectedBreak?.end,
            activeWeekdayIndexes: Set(1...7),
            defaultTimeZoneIdentifier: zone.identifier
        )
        let targetMinutes = max(15, desiredMinutes)
        var firstPartialCandidate: DateInterval?
        for day in days {
            let dayOpenings: [Range<Int>] = windows.compactMap { window in
                let start = max(window.start, day.interval.start)
                let end = min(window.end, day.interval.end)
                guard end > start else { return nil }
                let lower = day.minute(start, roundUp: true)
                let upper = day.minute(end)
                return lower < upper ? (lower..<upper) : nil
            }
            guard !dayOpenings.isEmpty else { continue }
            let gaps = schedule.freeTimeWindows(
                on: day.date,
                existingSessions: sessions,
                openings: dayOpenings,
                externalBusy: externalBusy
            )
            let alignedGaps: [(start: Int, end: Int)] = gaps.compactMap { gap in
                let snappedStart = ((gap.start + 14) / 15) * 15
                guard snappedStart + 15 <= gap.end else { return nil }
                return (snappedStart, gap.end)
            }
            if let exact = alignedGaps.first(where: { $0.end - $0.start >= targetMinutes }),
               let startDate = day.instant(at: exact.start) {
                return DateInterval(start: startDate, duration: Double(targetMinutes * 60))
            }
            if firstPartialCandidate == nil,
               let partial = alignedGaps.first,
               let startDate = day.instant(at: partial.start) {
                let dur = min(targetMinutes, ((partial.end - partial.start) / 15) * 15)
                if dur >= 15 {
                    firstPartialCandidate = DateInterval(start: startDate, duration: Double(dur * 60))
                }
            }
        }
        return firstPartialCandidate
    }

    // MARK: - Helpers

    private static func deadlineDate(for due: DueValue?, zone: TimeZone) -> Date? {
        switch due {
        case let .date(dateOnly):
            return (try? PlanningDay(dateOnly, timeZone: zone))?.interval.end
        case let .instant(instant):
            return instant.date
        case nil:
            return nil
        }
    }

    private static func isOverdue(_ due: DueValue?, todayStart: Date, now: Date, zone: TimeZone) -> Bool {
        switch due {
        case let .date(dateOnly):
            guard let day = try? PlanningDay(dateOnly, timeZone: zone) else { return false }
            return day.interval.start < todayStart
        case let .instant(instant):
            return instant.date < now
        case nil:
            return false
        }
    }

    static func formatShortDuration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let hours = Double(minutes) / 60.0
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return String(format: "%.1fh", hours)
    }

    private static func cleanMetadata(
        remainingMinutes: Int,
        estimatedMinutes: Int?,
        bookedMinutes: Int,
        due: DueValue?,
        zone: TimeZone
    ) -> String {
        var parts: [String] = []
        if remainingMinutes > 0 {
            if bookedMinutes > 0 {
                parts.append("\(formatShortDuration(remainingMinutes)) left")
            } else {
                parts.append(formatShortDuration(remainingMinutes))
            }
        } else if let estimatedMinutes, estimatedMinutes > 0 {
            parts.append(formatShortDuration(estimatedMinutes))
        }

        if let dueText = shortDeadline(due, zone: zone) {
            parts.append(dueText)
        }
        return parts.joined(separator: " · ")
    }

    private static func shortDeadline(_ due: DueValue?, zone: TimeZone) -> String? {
        switch due {
        case let .date(dateOnly):
            guard let day = try? PlanningDay(dateOnly, timeZone: zone) else { return dateOnly.rawValue }
            return day.interval.start.formatted(Date.FormatStyle(timeZone: zone).month(.abbreviated).day())
        case let .instant(instant):
            return instant.date.formatted(Date.FormatStyle(timeZone: zone).month(.abbreviated).day())
        case nil:
            return nil
        }
    }
}
