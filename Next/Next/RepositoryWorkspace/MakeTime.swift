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
        var id: DomainID { review.task.id }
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
        let day = try PlanningDay(containing: start, timeZone: zone)
        guard start < end, end <= day.interval.end, end > now else {
            throw RepositoryError.invalidValue("planning window")
        }
        let availability = AvailabilitySchedule(workStartMinute: day.minute(max(start, now), roundUp: true),
            workEndMinute: day.minute(end),
            lunchStartMinute: nil, lunchEndMinute: nil, activeWeekdayIndexes: Set(1...7),
            defaultTimeZoneIdentifier: zone.identifier)
        let sessions = snapshot.scheduleProjection.sessions
        let proposals = try SchedulingConstraintSolverV2.proposeSchedule(tasks: tasks, existingSessions: sessions,
            targetDates: [day.date], availability: availability, notBefore: now, blockLimit: blockLimit)
        freeMinutes = availability.freeTimeWindows(on: day.date, existingSessions: sessions)
            .reduce(0) { $0 + $1.end - $1.start }
        proposedMinutes = proposals.reduce(0) { $0 + $1.endMinute - $1.startMinute }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: sessions, by: \.taskId)
        // Count only known estimates. Missing effort and fragmented time can make the true gap larger.
        var needs: [DomainID: Int] = [:]
        var knownDemand = 0
        for task in tasks where task.content.status == .open {
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            let minutes = SchedulingConstraintSolverV2.minutesToPlace(task, sessions: grouped[task.id] ?? [], now: now, cutoff: cutoff)
            needs[task.id] = minutes
            if task.content.estimateSeconds != nil && cutoff > max(start, now) {
                knownDemand += min(minutes, Int.max - knownDemand)
            }
        }
        shortfall = max(0, knownDemand - freeMinutes)
        choices = proposals.compactMap { proposal in
            guard let task = byID[proposal.taskId], case let .resolved(a, b, _) = proposal.timing else { return nil }
            let review = MakeTimeReview(task: task, binding: snapshot.binding, window: DateInterval(start: start, end: end),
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
            if task.content.estimateSeconds == nil {
                reasons.append("\(minutes) min assumed")
            } else if let total = needs[task.id], total > minutes {
                reasons.append("\(total - minutes) min left to book")
            } else {
                reasons.append("\(minutes) min to book")
            }
            return Choice(review: review, start: a.date, end: b.date, reason: reasons.joined(separator: " · "))
        }
        let placed = Set(choices.map(\.id))
        unplaced = try tasks.compactMap { task in
            guard task.content.status == .open, !placed.contains(task.id) else { return nil }
            let cutoff = try SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)
            let minutes = needs[task.id] ?? 0
            let title = task.content.title
            if minutes == 0 {
                return task.content.estimateSeconds == nil ? "\(title) · Already booked, estimate unknown" : nil
            }
            if cutoff <= max(start, now) { return "\(title) · Deadline before this opening" }
            let effort = task.content.estimateSeconds == nil ? "30 min assumed" : "\(minutes) min"
            return "\(title) · No continuous opening for \(effort)" + (cutoff < end ? " before deadline" : "")
        }
    }
}
