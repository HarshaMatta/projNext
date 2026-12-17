import Foundation
import NextDomain

/// Exclusions affect only this proposed workload, never the occupancy of saved sessions.
struct PlanningSelection {
    var focus: DomainID?
    var excluded: Set<DomainID> = []
    var includedBacklog: Set<DomainID> = []

    func includes(_ task: TaskProjection) -> Bool {
        !excluded.contains(task.id)
            && (task.content.ticketPlanning.state != .backlog || includedBacklog.contains(task.id))
    }

    mutating func include(_ task: TaskProjection, enabled: Bool) {
        if enabled {
            excluded.remove(task.id)
            if task.content.ticketPlanning.state == .backlog { includedBacklog.insert(task.id) }
        } else {
            excluded.insert(task.id)
            includedBacklog.remove(task.id)
        }
    }

    func candidates(in tasks: [TaskProjection]) -> [TaskProjection] {
        if let focus { return tasks.filter { $0.id == focus } }
        return tasks.filter(includes)
    }
}

/// Only an explicitly selected session can move. Its old slot remains unavailable
/// during search because it is the time the person can no longer use.
struct SessionMove: Identifiable {
    var id: DomainID { session.id }
    let session: SessionProjection
    let revision: Int64
    let original: DateInterval

    init?(_ session: SessionProjection, in snapshot: RepositorySnapshot) {
        guard let revision = snapshot.entity(session.id)?.confirmedRevision,
              session.pendingState == nil, session.localActionStatus == nil, session.importProvenance == nil,
              case let .resolved(a, b, _) = session.timing, a.date < b.date else { return nil }
        self.session = session
        self.revision = revision
        original = DateInterval(start: a.date, end: b.date)
    }

    /// Snap a user-edited start to millisecond wire precision before preserving duration.
    static func adjustedInterval(from start: Date, duration: TimeInterval) -> (start: Date, end: Date) {
        let snapped = Date(timeIntervalSince1970: (start.timeIntervalSince1970 * 1000).rounded() / 1000)
        return (snapped, snapped.addingTimeInterval(duration))
    }
}

extension ScheduleProjection {
    // A remote device can take a locally free slot. Keep both records editable
    // and mark both ends of every collision, including nested intervals.
    var overlappingSessionIDs: Set<DomainID> {
        let intervals = sessions.compactMap { session -> (id: DomainID, start: Date, end: Date)? in
            guard case let .resolved(start, end, _) = session.timing else { return nil }
            return (session.id, start.date, end.date)
        }.sorted { $0.start < $1.start }
        var conflicts = Set<DomainID>()
        guard var longest = intervals.first else { return conflicts }
        for next in intervals.dropFirst() {
            if next.start < longest.end {
                conflicts.insert(next.id)
                conflicts.insert(longest.id)
            }
            if next.end > longest.end { longest = next }
        }
        return conflicts
    }

    func validateManualBooking(id: DomainID?, start: Date, end: Date, zone: TimeZone) throws {
        guard end > start else { throw RepositoryError.invalidValue("session time") }
        // A zone-only change preserves instants even if imported or remote
        // sessions already overlap. Moving or resizing must clear other bookings.
        if let id, let current = sessions.first(where: { $0.id == id }),
           case let .resolved(a, b, _) = current.timing, a.date == start, b.date == end { return }
        for other in sessions where other.id != id {
            switch other.timing {
            case let .resolved(a, b, _):
                if start < b.date && end > a.date { throw RepositoryError.invalidValue("occupied") }
            case let .legacyLocalUnresolved(date, a, b, _):
                let day = try PlanningDay(date, timeZone: zone)
                guard start < day.interval.end, end > day.interval.start else { continue }
                try day.validateOutsideUnresolvedBooking(start: start, end: end, lower: a, upper: b)
            }
        }
    }
}

private extension PlanningDay {
    func validateOutsideUnresolvedBooking(start: Date, end: Date, lower: Int64, upper: Int64) throws {
        // Unresolved wall-clock boundaries can occur twice after a fall-back.
        // Reserve the full possible interval until the booking is resolved.
        func boundary(_ minute: Int64, repeated: Calendar.RepeatedTimePolicy) -> Date? {
            if minute == 1440 { return interval.end }
            let label = DateComponents(hour: Int(minute / 60), minute: Int(minute % 60), second: 0)
            guard let instant = calendar.nextDate(after: interval.start.addingTimeInterval(-1),
                matching: label, matchingPolicy: .strict, repeatedTimePolicy: repeated),
                instant < interval.end else { return nil }
            return instant
        }

        guard let from = boundary(lower, repeated: .first), let to = boundary(upper, repeated: .last),
              start >= to || end <= from else { throw RepositoryError.invalidValue("occupied") }
    }
}

/// A review is local to this sheet. Only the chosen block goes to the existing session command.
struct MakeTimeReview {
    let task: TaskProjection
    let binding: WorkspaceBinding
    let window: DateInterval
    let day: PlanningDay
    let bookings: [SessionProjection]
    var move: SessionMove? = nil
    var projectTarget: DateOnly? = nil
    var checkedCalendar = false

    func validate(in fresh: RepositorySnapshot, start: Date, end: Date, now: Date) throws {
        guard fresh.binding == binding, fresh.taskProjections.first(where: { $0.id == task.id }) == task,
              task.content.status == .open else { throw RepositoryError.revisionConflict }
        if task.confirmedRevision == nil {
            guard fresh.outbox.contains(where: {
                $0.request.entityId == task.id && $0.request.action == .createTask && $0.state == .pending
            }) else { throw RepositoryError.revisionConflict }
        }
        let sessions = fresh.scheduleProjection.sessions
        guard sessions.filter({ $0.taskId == task.id }) == bookings else { throw RepositoryError.revisionConflict }
        let currentTarget = fresh.projectProjections.first { $0.id == task.content.projectId }?.content.planning?.target
        guard currentTarget == projectTarget else { throw RepositoryError.revisionConflict }
        let cutoff = try SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: projectTarget, in: day.calendar.timeZone)
        guard start >= max(window.start, now), end > start, end <= min(window.end, cutoff) else {
            throw RepositoryError.invalidValue("planning window")
        }
        if let move {
            guard move.session.taskId == task.id, sessions.contains(move.session),
                  fresh.entity(move.session.id)?.confirmedRevision == move.revision,
                  abs(end.timeIntervalSince(start) - move.original.duration) <= 0.0015 else { throw RepositoryError.revisionConflict }
        }
        for session in sessions {
            switch session.timing {
            case .resolved(let a, let b, _):
                if start < b.date && end > a.date { throw RepositoryError.invalidValue("occupied") }
            case .legacyLocalUnresolved(let date, let a, let b, _) where date == day.date:
                try day.validateOutsideUnresolvedBooking(start: start, end: end, lower: a, upper: b)
            default: break
            }
        }
    }
}

struct MakeTimePlan {
    struct Choice: Identifiable {
        var id: Date { start }
        var taskID: DomainID { review.task.id }
        let review: MakeTimeReview
        let start: Date
        let end: Date
        let reason: String
        let warning: String?

        init(review: MakeTimeReview, start: Date, end: Date, reason: String, warning: String? = nil) {
            self.review = review
            self.start = start
            self.end = end
            self.reason = reason
            self.warning = warning
        }
    }
    struct ReplanSuggestion: Identifiable {
        var id: DomainID { move.session.id }
        let move: SessionMove
        let movingTaskTitle: String
        let blockedTaskTitle: String
        let freedMinutes: Int
        let alternative: Choice?
    }
    struct CapacityAlternatives {
        let postpone: TaskProjection?
        let extraOpening: DateInterval?
    }

    let choices: [Choice]
    let unplaced: [String]
    let freeMinutes: Int
    let proposedMinutes: Int
    let shortfall: Int
    let hasDisputedBookings: Bool
    let capacityAlternatives: CapacityAlternatives?
    let backlogMinutes: Int
    let overdueCount: Int
    let unknownEstimateCount: Int
    let tradeoffs: [String]
    let replanSuggestions: [ReplanSuggestion]

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], start: Date, end: Date,
         zone: TimeZone, now: Date, blockLimit: Int? = nil, focused: Bool = false) throws {
        guard start < end else { throw RepositoryError.invalidValue("planning window") }
        try self.init(snapshot: snapshot, tasks: tasks, windows: [DateInterval(start: start, end: end)],
                      zone: zone, now: now, blockLimit: blockLimit, splitWork: false, focused: focused)
    }

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], windows: [DateInterval],
         zone: TimeZone, now: Date, blockLimit: Int? = nil, splitWork: Bool = true, focused: Bool = false, move: SessionMove? = nil,
         externalBusy: [DateInterval] = [], checkedCalendar: Bool = false,
         protectedBreak: WorkspacePlanningPreferences.Hours? = nil) throws {
        let projectTargets = Dictionary(uniqueKeysWithValues: snapshot.projectProjections.compactMap { project in
            project.content.planning?.target.map { (project.id, $0) }
        })
        func target(for task: TaskProjection) -> DateOnly? { task.content.projectId.flatMap { projectTargets[$0] } }
        var openings: [DateOnly: [Range<Int>]] = [:]
        var days: [DateOnly: PlanningDay] = [:]
        for window in windows where window.end > now {
            let day = try PlanningDay(containing: window.start, timeZone: zone)
            guard window.end <= day.interval.end else { throw RepositoryError.invalidValue("planning window") }
            let lower = day.minute(max(now, window.start), roundUp: true)
            let upper = day.minute(window.end)
            guard lower < upper else { continue }
            days[day.date] = day
            openings[day.date, default: []].append(lower..<upper)
        }
        guard let start = windows.map(\.start).min(), let end = windows.map(\.end).max(), !days.isEmpty else {
            throw RepositoryError.invalidValue("planning window")
        }
        let availability = AvailabilitySchedule(workStartMinute: 0, workEndMinute: 1440,
            lunchStartMinute: nil, lunchEndMinute: nil, activeWeekdayIndexes: Set(1...7),
            defaultTimeZoneIdentifier: zone.identifier)
        let sessions = snapshot.scheduleProjection.sessions
        var gaps: [DateInterval] = []
        for day in days.values {
            for gap in availability.freeTimeWindows(on: day.date, existingSessions: sessions, openings: openings[day.date], externalBusy: externalBusy) {
                guard let from = day.instant(at: gap.start) else { continue }
                gaps.append(DateInterval(start: from, duration: Double(gap.end - gap.start) * 60))
            }
        }
        freeMinutes = gaps.reduce(0) { $0 + Int($1.duration / 60) }
        let horizon = days.values.map(\.interval.end).max() ?? end
        let bookings = PlanningBookings(sessions: sessions, now: now)
        let grouped = bookings.sessionsByTask
        hasDisputedBookings = tasks.contains { bookings.disputedSeconds(for: $0.id) > 0 }
        if let move {
            guard let task = tasks.first(where: { $0.id == move.session.taskId && $0.content.status == .open }),
                  sessions.contains(move.session), snapshot.entity(move.session.id)?.confirmedRevision == move.revision
            else { throw RepositoryError.revisionConflict }
            let cutoff = try SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: target(for: task), in: zone)
            let duration = move.original.duration
            let booked = sessions.filter { $0.taskId == task.id }
            let outside = snapshot.taskProjections.filter {
                $0.id != task.id && $0.content.status == .open && ($0.content.due != nil || target(for: $0) != nil)
            }
            let prioritizedOutside = SchedulingConstraintSolverV2.prioritizedTasks(outside, on: days.values.max(by: { $0.interval.end < $1.interval.end }))
            var moveChoices: [Choice] = []
            for gap in gaps.sorted(by: { $0.start < $1.start }) {
                let firstEnd = gap.start.addingTimeInterval(duration)
                guard firstEnd <= min(gap.end, cutoff) else { continue }
                let day = try PlanningDay(containing: gap.start, timeZone: zone)
                let review = MakeTimeReview(task: task, binding: snapshot.binding, window: gap,
                    day: day, bookings: booked, move: move, projectTarget: target(for: task), checkedCalendar: checkedCalendar)
                let minutesLabel = Int(ceil(duration / 60))
                func makeChoice(startAt candidateStart: Date) throws -> Choice? {
                    let candidateEnd = candidateStart.addingTimeInterval(duration)
                    guard candidateStart >= gap.start, candidateEnd <= min(gap.end, cutoff) else { return nil }
                    let direction = candidateStart < move.original.start ? "Earlier" : "Later"
                    let reason = "\(direction) · Keeps \(minutesLabel) min · Other bookings stay fixed"
                    let slot = DateInterval(start: candidateStart, end: candidateEnd)
                    let warnings = try Self.deadlineWarnings(
                        outside: prioritizedOutside,
                        bookings: bookings, projectTargets: projectTargets,
                        gaps: gaps,
                        consuming: [slot],
                        zone: zone,
                        now: now,
                        horizon: horizon,
                        onlyIfConsumedBeforeCutoff: true,
                        includeUnknownEffort: false
                    )
                    return Choice(review: review, start: candidateStart, end: candidateEnd, reason: reason, warning: warnings.first)
                }
                if let firstChoice = try makeChoice(startAt: gap.start) {
                    moveChoices.append(firstChoice)
                    if firstChoice.warning != nil {
                        // Also propose the first post-deadline slot inside the same gap so
                        // moving a flexible block doesn't needlessly crowd an urgent task.
                        let cutoffsInsideGap = try prioritizedOutside.compactMap { other -> Date? in
                            let otherCutoff = try SchedulingConstraintSolverV2.effectiveCutoff(other.content.due, projectTarget: target(for: other), in: zone)
                            return otherCutoff > gap.start && otherCutoff < gap.end ? otherCutoff : nil
                        }.sorted()
                        for candidateCutoff in cutoffsInsideGap {
                            if let later = try makeChoice(startAt: candidateCutoff), later.warning == nil {
                                moveChoices.append(later)
                                break
                            }
                        }
                    }
                }
            }
            choices = moveChoices
            proposedMinutes = choices.isEmpty ? 0 : Int(ceil(duration / 60))
            shortfall = 0
            capacityAlternatives = nil
            backlogMinutes = 0
            overdueCount = 0
            unknownEstimateCount = 0
            tradeoffs = choices.isEmpty || !choices.allSatisfy({ $0.warning != nil })
                ? []
                : Array(Set(choices.compactMap(\.warning))).sorted()
            replanSuggestions = []
            unplaced = choices.isEmpty ? ["No opening fits the original duration before the deadline. The saved time is unchanged."] : []
            return
        }
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tasks, existingSessions: sessions,
            targetDates: Array(days.keys), availability: availability, notBefore: now, blockLimit: blockLimit,
            openings: openings, splitWork: splitWork, projectTargets: projectTargets, externalBusy: externalBusy)
        proposedMinutes = proposals.reduce(0) { $0 + $1.endMinute - $1.startMinute }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        // Keep overdue work, deadline risk within this horizon, later/undated backlog, and unknown estimates separate.
        var needs: [DomainID: Int] = [:]
        var demand: [(task: TaskProjection, cutoff: Date, seconds: TimeInterval)] = []
        var laterEstimatedIDs: [DomainID] = []
        var overdue = 0
        var unknownEstimates = 0
        for task in tasks where task.content.status == .open {
            let cutoff = try SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: target(for: task), in: zone)
            let minutes = bookings.minutesToPlace(task, before: cutoff)
            needs[task.id] = minutes
            if cutoff <= now {
                if task.content.ticketPlanning.outstandingSeconds == nil || minutes > 0 { overdue += 1 }
            } else if let required = bookings.unallocatedSeconds(for: task, before: cutoff) {
                if focused || cutoff <= horizon {
                    if required > 0 { demand.append((task, min(cutoff, end), required)) }
                } else { laterEstimatedIDs.append(task.id) }
            } else if minutes > 0 {
                unknownEstimates += 1
            }
        }
        overdueCount = overdue
        unknownEstimateCount = unknownEstimates
        // A free Wednesday cannot cover a Tuesday deadline. Check each prefix.
        var demandSeconds: TimeInterval = 0
        var deficit: TimeInterval = 0
        let includesUnresolvedTime = sessions.contains { if case .legacyLocalUnresolved = $0.timing { return true }; return false }
        var firstShortage: Date?
        for item in demand.sorted(by: { $0.cutoff < $1.cutoff }) {
            demandSeconds += item.seconds
            let capacity = includesUnresolvedTime
                ? Double(Self.minutes(before: item.cutoff, in: gaps)) * 60
                : bookings.availableSeconds(in: windows, before: item.cutoff, externalBusy: externalBusy)
            if demandSeconds > capacity {
                firstShortage = firstShortage ?? item.cutoff
                deficit = max(deficit, demandSeconds - capacity)
            }
        }
        shortfall = hasDisputedBookings ? 0 : Int(min(ceil(deficit / 60), Double(Int.max / 2)))
        if !hasDisputedBookings, shortfall > 0, let firstShortage {
            let suggestedPostponement = focused ? nil : demand.map(\.task).sorted {
                let a = $0.content.priority?.rawValue ?? "P5", b = $1.content.priority?.rawValue ?? "P5"
                return a == b ? $0.id < $1.id : a > b
            }.first
            // The planning horizon can end before a due time. Search the rest
            // of the last planned date, but use the actual earliest cutoff.
            let deadlines = try demand.map { try SchedulingConstraintSolverV2.effectiveCutoff($0.task.content.due,
                projectTarget: target(for: $0.task), in: zone) }
            let cutoff = firstShortage < end ? firstShortage : min(horizon, deadlines.min() ?? firstShortage)
            let extra = Self.extraOpening(days: Array(days.values), start: max(start, now), cutoff: cutoff,
                shortfall: shortfall, offered: windows, sessions: sessions, externalBusy: externalBusy, protectedBreak: protectedBreak)
            capacityAlternatives = CapacityAlternatives(postpone: suggestedPostponement, extraOpening: extra)
        } else { capacityAlternatives = nil }
        var allocated: [DomainID: Int] = [:]
        choices = proposals.sorted { ($0.date.rawValue, $0.startMinute) < ($1.date.rawValue, $1.startMinute) }.compactMap { proposal in
            guard let task = byID[proposal.taskId], let day = days[proposal.date],
                  case let .resolved(a, b, _) = proposal.timing,
                  let gap = gaps.first(where: { $0.start <= a.date && b.date <= $0.end }) else { return nil }
            let review = MakeTimeReview(task: task, binding: snapshot.binding, window: gap,
                                        day: day, bookings: grouped[task.id] ?? [], projectTarget: target(for: task), checkedCalendar: checkedCalendar)
            var reasons: [String] = []
            if let due = task.content.due {
                switch due {
                case .date(let date): reasons.append("Due \(date.rawValue)")
                case .instant(let at): reasons.append("Due \(at.date.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            if let priority = task.content.priority { reasons.append(priority.rawValue) }
            let minutes = proposal.endMinute - proposal.startMinute
            allocated[task.id, default: 0] += minutes
            if task.content.ticketPlanning.outstandingSeconds == nil {
                reasons.append("\(minutes) min assumed")
            } else if let total = needs[task.id], total > minutes {
                reasons.append("\(minutes) min · \(total - minutes) min left if only this block is saved")
            } else {
                reasons.append("\(minutes) min to book")
            }
            return Choice(review: review, start: a.date, end: b.date, reason: reasons.joined(separator: " · "))
        }
        backlogMinutes = laterEstimatedIDs.reduce(0) { sum, id in
            sum + max(0, (needs[id] ?? 0) - (allocated[id] ?? 0))
        }
        // Excluding a due task must not make its deadline disappear. Show the
        // cost of accepting the proposed blocks, without adding it to selected demand.
        let outside = snapshot.taskProjections.filter {
            byID[$0.id] == nil && $0.content.status == .open && ($0.content.due != nil || target(for: $0) != nil)
        }
        let prioritizedOutside = SchedulingConstraintSolverV2.prioritizedTasks(outside, on: days.values.max(by: { $0.interval.end < $1.interval.end }))
        tradeoffs = try Self.deadlineWarnings(
            outside: prioritizedOutside,
            bookings: bookings, projectTargets: projectTargets,
            gaps: gaps,
            consuming: choices.map { DateInterval(start: $0.start, end: $0.end) },
            zone: zone,
            now: now,
            horizon: horizon,
            onlyIfConsumedBeforeCutoff: false,
            includeUnknownEffort: true
        )
        unplaced = try tasks.compactMap { task in
            guard task.content.status == .open else { return nil }
            let cutoff = try SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: target(for: task), in: zone)
            let minutes = needs[task.id] ?? 0
            let title = task.content.title
            if let placed = allocated[task.id] {
                guard placed < minutes, blockLimit == nil else { return nil }
                return "\(title) · \(minutes - placed) min still needed" + (cutoff <= end ? " before deadline" : " beyond this plan")
            }
            if minutes == 0 {
                return task.content.ticketPlanning.outstandingSeconds == nil ? "\(title) · Already booked, estimate unknown" : nil
            }
            if cutoff <= max(start, now) { return "\(title) · Deadline before this opening" }
            let effort = task.content.ticketPlanning.outstandingSeconds == nil ? "30 min assumed" : "\(minutes) min"
            return "\(title) · No continuous opening for \(effort)" + (cutoff < end ? " before deadline" : "")
        }
        replanSuggestions = try Self.bottleneckSuggestions(
            snapshot: snapshot,
            tasks: tasks,
            needs: needs,
            allocated: allocated,
            windows: windows,
            start: start,
            end: end,
            zone: zone,
            now: now,
            blockLimit: blockLimit,
            focused: focused,
            lastDay: days.values.max(by: { $0.interval.end < $1.interval.end }), projectTargets: projectTargets,
            externalBusy: externalBusy, checkedCalendar: checkedCalendar
        )
    }

    private static func extraOpening(days: [PlanningDay], start: Date, cutoff: Date, shortfall: Int,
                                     offered: [DateInterval], sessions: [SessionProjection], externalBusy: [DateInterval],
                                     protectedBreak: WorkspacePlanningPreferences.Hours?) -> DateInterval? {
        for day in days.sorted(by: { $0.interval.start < $1.interval.start }) where day.interval.start < cutoff {
            let availability = AvailabilitySchedule(workStartMinute: 0, workEndMinute: 1440,
                lunchStartMinute: protectedBreak?.start, lunchEndMinute: protectedBreak?.end,
                defaultTimeZoneIdentifier: day.calendar.timeZone.identifier)
            let extras = availability.freeTimeWindows(on: day.date, existingSessions: sessions, externalBusy: offered + externalBusy)
            for gap in extras {
                let next = max(day.minute(start, roundUp: true), gap.start)
                guard next < gap.end, let earliest = day.instant(at: next), earliest < cutoff else { continue }
                let length = min(ceil(Double(shortfall) / 15) * 900, Double(gap.end - next) * 60)
                let end = earliest.addingTimeInterval(length)
                if length >= 900 && end <= cutoff { return DateInterval(start: earliest, end: end) }
            }
        }
        return nil
    }

    private static func deadlineWarnings(
        outside: [TaskProjection],
        bookings: PlanningBookings,
        projectTargets: [DomainID: DateOnly],
        gaps: [DateInterval],
        consuming: [DateInterval],
        zone: TimeZone,
        now: Date,
        horizon: Date,
        onlyIfConsumedBeforeCutoff: Bool,
        includeUnknownEffort: Bool
    ) throws -> [String] {
        var outsideDemand = 0
        var warnings: [String] = []
        for task in outside {
            let target = task.content.projectId.flatMap { projectTargets[$0] }
            let cutoff = try SchedulingConstraintSolverV2.effectiveCutoff(task.content.due, projectTarget: target, in: zone)
            guard cutoff > now, cutoff <= horizon else { continue }
            let remaining = bookings.minutesToPlace(task, before: cutoff)
            guard remaining > 0 else { continue }
            guard task.content.ticketPlanning.outstandingSeconds != nil else {
                if includeUnknownEffort {
                    warnings.append("\(task.content.title) is also due. Its effort is unknown.")
                }
                continue
            }
            let available = Self.minutes(before: cutoff, in: gaps)
            let used = consuming.reduce(0) { sum, slot in
                sum + max(0, Int(min(cutoff, slot.end).timeIntervalSince(slot.start) / 60))
            }
            if onlyIfConsumedBeforeCutoff && used == 0 { continue }
            let room = max(0, available - used - outsideDemand)
            if remaining > room {
                warnings.append("\(task.content.title) needs \(remaining) min. Only \(room) min would remain before its deadline in these hours.")
            }
            outsideDemand += min(remaining, Int.max - outsideDemand)
        }
        return warnings
    }

    private static func bottleneckSuggestions(
        snapshot: RepositorySnapshot,
        tasks: [TaskProjection],
        needs: [DomainID: Int],
        allocated: [DomainID: Int],
        windows: [DateInterval],
        start: Date,
        end: Date,
        zone: TimeZone,
        now: Date,
        blockLimit: Int?,
        focused: Bool,
        lastDay: PlanningDay?,
        projectTargets: [DomainID: DateOnly],
        externalBusy: [DateInterval],
        checkedCalendar: Bool
    ) throws -> [ReplanSuggestion] {
        guard blockLimit == nil else { return [] }
        let blockedTasks = SchedulingConstraintSolverV2.prioritizedTasks(
            tasks.filter { task in
                task.content.status == .open && (allocated[task.id] ?? 0) < (needs[task.id] ?? 0)
            },
            on: lastDay
        )
        guard !blockedTasks.isEmpty else { return [] }
        let taskByID = Dictionary(uniqueKeysWithValues: snapshot.taskProjections.map { ($0.id, $0) })
        let moves = snapshot.scheduleProjection.sessions.compactMap { SessionMove($0, in: snapshot) }
        guard !moves.isEmpty else { return [] }
        var seenSessions = Set<DomainID>()
        var suggestions: [ReplanSuggestion] = []
        for blocked in blockedTasks {
            let blockedTarget = blocked.content.projectId.flatMap { projectTargets[$0] }
            let blockedCutoff = try SchedulingConstraintSolverV2.effectiveCutoff(blocked.content.due, projectTarget: blockedTarget, in: zone)
            let lowerBound = max(start, now)
            let upperBound = min(blockedCutoff, end)
            guard upperBound > lowerBound else { continue }
            let blockedPriority = blocked.content.priority?.rawValue ?? "P5"
            for candidateMove in moves where candidateMove.session.taskId != blocked.id && !seenSessions.contains(candidateMove.session.id) {
                guard let owner = taskByID[candidateMove.session.taskId], owner.content.status == .open else { continue }
                let ownerTarget = owner.content.projectId.flatMap { projectTargets[$0] }
                let ownerCutoff = try SchedulingConstraintSolverV2.effectiveCutoff(owner.content.due, projectTarget: ownerTarget, in: zone)
                guard ownerCutoff > lowerBound else { continue }
                let ownerPriority = owner.content.priority?.rawValue ?? "P5"
                let yields = focused || blockedCutoff < ownerCutoff || (blockedCutoff == ownerCutoff && blockedPriority < ownerPriority)
                guard yields else { continue }
                let overlapSeconds = windows.reduce(0.0) { sum, window in
                    let clippedStart = max(window.start, lowerBound)
                    let clippedEnd = min(window.end, upperBound)
                    guard clippedEnd > clippedStart else { return sum }
                    let bound = DateInterval(start: clippedStart, end: clippedEnd)
                    guard let hit = candidateMove.original.intersection(with: bound) else { return sum }
                    return sum + hit.duration
                }
                let freedMinutes = Int(overlapSeconds / 60)
                let deficit = (needs[blocked.id] ?? 0) - (allocated[blocked.id] ?? 0)
                guard freedMinutes > 0, freedMinutes >= min(15, deficit) else { continue }
                let altPlan = try? MakeTimePlan(snapshot: snapshot, tasks: [owner], windows: windows,
                    zone: zone, now: now, move: candidateMove, externalBusy: externalBusy, checkedCalendar: checkedCalendar)
                let alternative = altPlan?.choices.first(where: { $0.warning == nil && $0.start >= upperBound })
                    ?? altPlan?.choices.first(where: { $0.warning == nil })
                    ?? altPlan?.choices.first
                if alternative == nil && ownerCutoff <= end { continue }
                seenSessions.insert(candidateMove.session.id)
                suggestions.append(ReplanSuggestion(
                    move: candidateMove,
                    movingTaskTitle: owner.content.title,
                    blockedTaskTitle: blocked.content.title,
                    freedMinutes: freedMinutes,
                    alternative: alternative
                ))
                if suggestions.count == 3 { return suggestions }
            }
        }
        return suggestions
    }

    private static func minutes(before cutoff: Date, in gaps: [DateInterval]) -> Int {
        gaps.reduce(0) { sum, gap in
            sum + max(0, Int(min(cutoff, gap.end).timeIntervalSince(gap.start) / 60))
        }
    }
}

/// Preview block rendered on the timeline as a dashed Layer 4 suggestion before the user accepts.
struct MakeTimePreviewBlock: Identifiable, Equatable {
    let id: UUID
    let taskID: DomainID
    let title: String
    let projectID: DomainID?
    let start: Date
    let end: Date
    let review: MakeTimeReview?
    let endsAfterDeadline: Bool

    init(
        id: UUID = UUID(),
        taskID: DomainID,
        title: String,
        projectID: DomainID?,
        start: Date,
        end: Date,
        review: MakeTimeReview? = nil,
        endsAfterDeadline: Bool = false
    ) {
        self.id = id
        self.taskID = taskID
        self.title = title
        self.projectID = projectID
        self.start = start
        self.end = end
        self.review = review
        self.endsAfterDeadline = endsAfterDeadline
    }

    static func == (lhs: MakeTimePreviewBlock, rhs: MakeTimePreviewBlock) -> Bool {
        lhs.id == rhs.id && lhs.taskID == rhs.taskID && lhs.start == rhs.start && lhs.end == rhs.end && lhs.endsAfterDeadline == rhs.endsAfterDeadline
    }
}
