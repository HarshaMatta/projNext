import Foundation
import NextDomain

/// Exclusions affect only this proposed workload, never the occupancy of saved sessions.
struct PlanningSelection {
    var focus: DomainID?
    var excluded: Set<DomainID> = []

    func candidates(in tasks: [TaskProjection]) -> [TaskProjection] {
        if let focus { return tasks.filter { $0.id == focus } }
        return tasks.filter { !excluded.contains($0.id) }
    }
}

/// Only an explicitly selected session can move. Its old slot remains unavailable
/// during search because it is the time the person can no longer use.
struct SessionMove {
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

/// A review is local to this sheet. Only the chosen block goes to the existing session command.
struct MakeTimeReview {
    let task: TaskProjection
    let binding: WorkspaceBinding
    let window: DateInterval
    let day: PlanningDay
    let bookings: [SessionProjection]
    var move: SessionMove? = nil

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
        let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: day.calendar.timeZone)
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
                guard let from = day.instant(at: Int(a)), let to = day.instant(at: Int(b)),
                      start >= to || end <= from else { throw RepositoryError.invalidValue("occupied") }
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
    }
    let choices: [Choice]
    let unplaced: [String]
    let freeMinutes: Int
    let proposedMinutes: Int
    let shortfall: Int
    let tradeoffs: [String]

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], start: Date, end: Date,
         zone: TimeZone, now: Date, blockLimit: Int? = nil) throws {
        guard start < end else { throw RepositoryError.invalidValue("planning window") }
        try self.init(snapshot: snapshot, tasks: tasks, windows: [DateInterval(start: start, end: end)],
                      zone: zone, now: now, blockLimit: blockLimit, splitWork: false)
    }

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], windows: [DateInterval],
         zone: TimeZone, now: Date, blockLimit: Int? = nil, splitWork: Bool = true, move: SessionMove? = nil) throws {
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
            for gap in availability.freeTimeWindows(on: day.date, existingSessions: sessions, openings: openings[day.date]) {
                guard let from = day.instant(at: gap.start) else { continue }
                gaps.append(DateInterval(start: from, duration: Double(gap.end - gap.start) * 60))
            }
        }
        freeMinutes = gaps.reduce(0) { $0 + Int($1.duration / 60) }
        if let move {
            guard let task = tasks.first(where: { $0.id == move.session.taskId && $0.content.status == .open }),
                  sessions.contains(move.session), snapshot.entity(move.session.id)?.confirmedRevision == move.revision
            else { throw RepositoryError.revisionConflict }
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            let duration = move.original.duration
            let booked = sessions.filter { $0.taskId == task.id }
            choices = try gaps.sorted { $0.start < $1.start }.compactMap { gap in
                let finish = gap.start.addingTimeInterval(duration)
                guard finish <= min(gap.end, cutoff) else { return nil }
                let day = try PlanningDay(containing: gap.start, timeZone: zone)
                let review = MakeTimeReview(task: task, binding: snapshot.binding, window: gap,
                    day: day, bookings: booked, move: move)
                let direction = gap.start < move.original.start ? "Earlier" : "Later"
                let reason = "\(direction) · Keeps \(Int(ceil(duration / 60))) min · Other bookings stay fixed"
                return Choice(review: review, start: gap.start, end: finish, reason: reason)
            }
            proposedMinutes = choices.isEmpty ? 0 : Int(ceil(duration / 60))
            shortfall = 0
            tradeoffs = []
            unplaced = choices.isEmpty ? ["No opening fits the original duration before the deadline. The saved time is unchanged."] : []
            return
        }
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tasks, existingSessions: sessions,
            targetDates: Array(days.keys), availability: availability, notBefore: now, blockLimit: blockLimit,
            openings: openings, splitWork: splitWork)
        proposedMinutes = proposals.reduce(0) { $0 + $1.endMinute - $1.startMinute }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: sessions, by: \.taskId)
        // Count only known estimates. Missing effort and fragmented time can make the true gap larger.
        var needs: [DomainID: Int] = [:]
        var demand: [(Date, Int)] = []
        for task in tasks where task.content.status == .open {
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            let minutes = SchedulingConstraintSolverV2.minutesToPlace(task, sessions: grouped[task.id] ?? [], now: now, cutoff: cutoff)
            needs[task.id] = minutes
            if task.content.estimateSeconds != nil && cutoff > now {
                demand.append((min(cutoff, end), minutes))
            }
        }
        // A free Wednesday cannot cover a Tuesday deadline. Check each prefix.
        var total = 0, deficit = 0
        for (cutoff, minutes) in demand.sorted(by: { $0.0 < $1.0 }) {
            total += min(minutes, Int.max - total)
            let capacity = Self.minutes(before: cutoff, in: gaps)
            deficit = max(deficit, total - capacity)
        }
        shortfall = deficit
        var allocated: [DomainID: Int] = [:]
        choices = proposals.sorted { ($0.date.rawValue, $0.startMinute) < ($1.date.rawValue, $1.startMinute) }.compactMap { proposal in
            guard let task = byID[proposal.taskId], let day = days[proposal.date],
                  case let .resolved(a, b, _) = proposal.timing,
                  let gap = gaps.first(where: { $0.start <= a.date && b.date <= $0.end }) else { return nil }
            let review = MakeTimeReview(task: task, binding: snapshot.binding, window: gap,
                                        day: day, bookings: grouped[task.id] ?? [])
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
            if task.content.estimateSeconds == nil {
                reasons.append("\(minutes) min assumed")
            } else if let total = needs[task.id], total > minutes {
                reasons.append("\(minutes) min · \(total - minutes) min left if only this block is saved")
            } else {
                reasons.append("\(minutes) min to book")
            }
            return Choice(review: review, start: a.date, end: b.date, reason: reasons.joined(separator: " · "))
        }
        // Excluding a due task must not make its deadline disappear. Show the
        // cost of accepting the proposed blocks, without adding it to selected demand.
        let horizon = days.values.map(\.interval.end).max() ?? end
        let proposed = choices
        let outside = snapshot.taskProjections.filter {
            byID[$0.id] == nil && $0.content.status == .open && $0.content.due != nil
        }
        var outsideDemand = 0
        var warnings: [String] = []
        for task in SchedulingConstraintSolverV2.prioritizedTasks(outside, on: days.values.max(by: { $0.interval.end < $1.interval.end })) {
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            guard cutoff > now, cutoff <= horizon else { continue }
            let remaining = SchedulingConstraintSolverV2.minutesToPlace(task, sessions: grouped[task.id] ?? [],
                now: now, cutoff: cutoff)
            guard remaining > 0 else { continue }
            guard task.content.estimateSeconds != nil else {
                warnings.append("\(task.content.title) is also due. Its effort is unknown.")
                continue
            }
            let available = Self.minutes(before: cutoff, in: gaps)
            let used = proposed.reduce(0) { sum, choice in
                sum + max(0, Int(min(cutoff, choice.end).timeIntervalSince(choice.start) / 60))
            }
            let room = max(0, available - used - outsideDemand)
            if remaining > room {
                warnings.append("\(task.content.title) needs \(remaining) min. Only \(room) min would remain before its deadline in these hours.")
            }
            outsideDemand += min(remaining, Int.max - outsideDemand)
        }
        tradeoffs = warnings
        unplaced = try tasks.compactMap { task in
            guard task.content.status == .open else { return nil }
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            let minutes = needs[task.id] ?? 0
            let title = task.content.title
            if let placed = allocated[task.id] {
                guard placed < minutes, blockLimit == nil else { return nil }
                return "\(title) · \(minutes - placed) min still needed" + (cutoff <= end ? " before deadline" : " beyond this plan")
            }
            if minutes == 0 {
                return task.content.estimateSeconds == nil ? "\(title) · Already booked, estimate unknown" : nil
            }
            if cutoff <= max(start, now) { return "\(title) · Deadline before this opening" }
            let effort = task.content.estimateSeconds == nil ? "30 min assumed" : "\(minutes) min"
            return "\(title) · No continuous opening for \(effort)" + (cutoff < end ? " before deadline" : "")
        }
    }

    private static func minutes(before cutoff: Date, in gaps: [DateInterval]) -> Int {
        gaps.reduce(0) { sum, gap in
            sum + max(0, Int(min(cutoff, gap.end).timeIntervalSince(gap.start) / 60))
        }
    }
}
