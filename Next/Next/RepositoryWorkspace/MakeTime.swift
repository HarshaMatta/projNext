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

/// A review is local to this sheet. Only the chosen block goes to the existing session command.
struct MakeTimeReview {
    let task: TaskProjection
    let binding: WorkspaceBinding
    let window: DateInterval
    let day: PlanningDay
    let bookings: [SessionProjection]

    func validate(in fresh: RepositorySnapshot, start: Date, end: Date, now: Date) throws {
        guard fresh.binding == binding, fresh.taskProjections.first(where: { $0.id == task.id }) == task,
              task.content.status == .open else { throw RepositoryError.revisionConflict }
        let sessions = fresh.scheduleProjection.sessions
        guard sessions.filter({ $0.taskId == task.id }) == bookings else { throw RepositoryError.revisionConflict }
        let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: day.calendar.timeZone)
        guard start >= max(window.start, now), end > start, end <= min(window.end, cutoff) else {
            throw RepositoryError.invalidValue("planning window")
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

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], start: Date, end: Date,
         zone: TimeZone, now: Date, blockLimit: Int? = nil) throws {
        guard start < end else { throw RepositoryError.invalidValue("planning window") }
        try self.init(snapshot: snapshot, tasks: tasks, windows: [DateInterval(start: start, end: end)],
                      zone: zone, now: now, blockLimit: blockLimit, splitWork: false)
    }

    init(snapshot: RepositorySnapshot, tasks: [TaskProjection], windows: [DateInterval],
         zone: TimeZone, now: Date, blockLimit: Int? = nil, splitWork: Bool = true) throws {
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
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tasks, existingSessions: sessions,
            targetDates: Array(days.keys), availability: availability, notBefore: now, blockLimit: blockLimit,
            openings: openings, splitWork: splitWork)
        var gaps: [DateInterval] = []
        for day in days.values {
            for gap in availability.freeTimeWindows(on: day.date, existingSessions: sessions, openings: openings[day.date]) {
                guard let from = day.instant(at: gap.start) else { continue }
                gaps.append(DateInterval(start: from, duration: Double(gap.end - gap.start) * 60))
            }
        }
        freeMinutes = gaps.reduce(0) { $0 + Int($1.duration / 60) }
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
            if task.content.estimateSeconds != nil && cutoff > max(start, now) {
                demand.append((min(cutoff, end), minutes))
            }
        }
        // A free Wednesday cannot cover a Tuesday deadline. Check each prefix.
        var total = 0, deficit = 0
        for (cutoff, minutes) in demand.sorted(by: { $0.0 < $1.0 }) {
            total += min(minutes, Int.max - total)
            let capacity = gaps.reduce(0) { sum, gap in
                sum + max(0, Int(min(cutoff, gap.end).timeIntervalSince(gap.start) / 60))
            }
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
            } else if let total = needs[task.id], total > allocated[task.id, default: 0] {
                reasons.append("\(total - allocated[task.id, default: 0]) min left to book")
            } else {
                reasons.append("\(minutes) min to book")
            }
            return Choice(review: review, start: a.date, end: b.date, reason: reasons.joined(separator: " · "))
        }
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
}
