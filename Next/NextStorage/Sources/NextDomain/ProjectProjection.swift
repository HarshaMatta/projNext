import Foundation

/// Bookings are compared as half-open intervals across the workspace.
public struct PlanningBookings: Sendable {
    public let sessionsByTask: [DomainID: [SessionProjection]]
    public let busy: [DateInterval]
    public let disputed: [DateInterval]
    private let byTask: [DomainID: [DateInterval]]
    private let now: Date

    public init(sessions: [SessionProjection], now: Date) {
        self.now = now
        sessionsByTask = Dictionary(grouping: sessions, by: \.taskId)
        byTask = sessionsByTask.mapValues { records in
            Self.union(records.compactMap { session in
                guard case let .resolved(start, end, _) = session.timing,
                      max(now, start.date) < end.date else { return nil }
                return DateInterval(start: max(now, start.date), end: end.date)
            })
        }
        let intervals = byTask.values.flatMap { $0 }
        busy = Self.union(intervals)
        var deltas: [Date: Int] = [:]
        // Each task's intervals are already disjoint. A sweep count above one
        // therefore represents two or more different tasks claiming the time.
        for interval in intervals {
            deltas[interval.start, default: 0] += 1
            deltas[interval.end, default: 0] -= 1
        }
        let positions = deltas.keys.sorted()
        var running = 0
        var collisions: [DateInterval] = []
        for (start, end) in zip(positions, positions.dropFirst()) {
            running += deltas[start, default: 0]
            if running > 1 { collisions.append(DateInterval(start: start, end: end)) }
        }
        disputed = Self.union(collisions)
    }

    public func bookedSeconds(for id: DomainID, before cutoff: Date = .distantFuture) -> TimeInterval {
        Self.duration(byTask[id] ?? [], before: cutoff)
    }

    public func disputedSeconds(for id: DomainID, before cutoff: Date = .distantFuture) -> TimeInterval {
        Self.duration(Self.intersections(byTask[id] ?? [], disputed), before: cutoff)
    }

    public func unallocatedSeconds(for task: TaskProjection, before cutoff: Date) -> TimeInterval? {
        guard let remaining = task.content.ticketPlanning.outstandingSeconds else { return nil }
        let usable = max(0, bookedSeconds(for: task.id, before: cutoff) - disputedSeconds(for: task.id, before: cutoff))
        return max(0, Double(remaining) - usable)
    }

    public func minutesToPlace(_ task: TaskProjection, before cutoff: Date) -> Int {
        if let needed = unallocatedSeconds(for: task, before: cutoff) { return Int(ceil(needed / 60)) }
        // One suggested starter block for an unknown task carries no credited effort.
        return bookedSeconds(for: task.id, before: cutoff) == 0 ? 30 : 0
    }

    public func availableSeconds(in offered: [DateInterval], before cutoff: Date,
                                 externalBusy: [DateInterval] = []) -> TimeInterval {
        let clipped = Self.union(offered.compactMap {
            let start = max(now, $0.start), end = min(cutoff, $0.end)
            return start < end ? DateInterval(start: start, end: end) : nil
        })
        let occupied = externalBusy.isEmpty ? busy : Self.union(busy + externalBusy)
        return max(0, Self.duration(clipped) - Self.duration(Self.intersections(clipped, occupied)))
    }

    private static func duration(_ intervals: [DateInterval], before cutoff: Date = .distantFuture) -> TimeInterval {
        intervals.reduce(0) { $0 + max(0, min(cutoff, $1.end).timeIntervalSince($1.start)) }
    }

    private static func union(_ intervals: [DateInterval]) -> [DateInterval] {
        var merged: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) where interval.duration > 0 {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(interval.end, last.end))
            } else { merged.append(interval) }
        }
        return merged
    }

    private static func intersections(_ lhs: [DateInterval], _ rhs: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        var left = 0, right = 0
        while left < lhs.count && right < rhs.count {
            let a = lhs[left], b = rhs[right]
            let start = max(a.start, b.start), end = min(a.end, b.end)
            if start < end { result.append(DateInterval(start: start, end: end)) }
            if a.end < b.end { left += 1 } else { right += 1 }
        }
        return result
    }
}

public struct ProjectWorkProjection: Sendable {
    public struct Ticket: Identifiable, Sendable {
        public let task: TaskProjection
        public var id: DomainID { task.id }
        public let sessions: [SessionProjection]
        public let cutoff: Date
        public let limitedByProjectTarget: Bool
        public let booked, covered, late, excess, disputed: TimeInterval
        public let remaining: TimeInterval?
        public var unallocated: TimeInterval? { remaining.map { max(0, $0 - covered) } }
        public var completed: Bool { task.content.status == .completed }
    }

    public let project: ProjectProjection
    public let tickets: [Ticket]
    public let completedCount, unknownCompletionCount, unknownRemainingCount: Int
    public let completedSeconds, remainingSeconds, coveredSeconds, unallocatedSeconds: TimeInterval
    private let bookings: PlanningBookings
    private let now: Date

    public init(project: ProjectProjection, tasks: [TaskProjection], sessions: [SessionProjection], now: Date, zone: TimeZone) {
        self.project = project
        self.now = now
        let bookings = PlanningBookings(sessions: sessions, now: now)
        self.bookings = bookings
        let target = project.content.planning?.target.map { DueValue.date($0) }
        let targetCutoff = (try? SchedulingConstraintSolverV2.deadline(target, in: zone)) ?? .distantFuture
        let tickets = tasks.filter { $0.content.projectId == project.id }.map { task -> Ticket in
            let plan = task.content.ticketPlanning
            let taskCutoff = (try? SchedulingConstraintSolverV2.deadline(task.content.due, in: zone)) ?? .distantFuture
            let cutoff = min(taskCutoff, targetCutoff)
            let booked = bookings.bookedSeconds(for: task.id)
            let beforeCutoff = bookings.bookedSeconds(for: task.id, before: cutoff)
            let disputed = bookings.disputedSeconds(for: task.id)
            let usable = max(0, beforeCutoff - bookings.disputedSeconds(for: task.id, before: cutoff))
            let remaining = plan.outstandingSeconds.map(Double.init)
            let covered = remaining.map { min($0, usable) } ?? 0
            return Ticket(task: task, sessions: bookings.sessionsByTask[task.id] ?? [], cutoff: cutoff,
                          limitedByProjectTarget: targetCutoff < taskCutoff, booked: booked, covered: covered,
                          late: max(0, booked - beforeCutoff), excess: remaining == nil ? 0 : max(0, usable - covered),
                          disputed: disputed, remaining: remaining)
        }
        self.tickets = tickets
        let finished = tickets.filter(\.completed)
        let open = tickets.filter { !$0.completed }
        let credit = finished.compactMap { $0.task.content.ticketPlanning.earnedSeconds }
        completedCount = finished.count
        unknownCompletionCount = finished.count - credit.count
        unknownRemainingCount = open.filter { $0.remaining == nil }.count
        completedSeconds = credit.reduce(0) { $0 + Double($1) }
        remainingSeconds = open.compactMap(\.remaining).reduce(0, +)
        coveredSeconds = open.map(\.covered).reduce(0, +)
        unallocatedSeconds = open.compactMap(\.unallocated).reduce(0, +)
    }

    public struct Risk: Equatable, Sendable {
        public let minimumShortage: TimeInterval?
        public let overdue: Int
    }

    public func risk(available: [DateInterval]) -> Risk {
        let open = tickets.filter { !$0.completed }
        let overdue = open.filter { $0.cutoff <= now && ($0.unallocated ?? 1) > 0 }.count
        let due = open.filter { $0.cutoff > now && $0.cutoff != .distantFuture && ($0.unallocated ?? 0) > 0 }
            .sorted { $0.cutoff < $1.cutoff }
        if open.contains(where: { $0.disputed > 0 }) { return Risk(minimumShortage: nil, overdue: overdue) }
        var demand: TimeInterval = 0
        var shortage: TimeInterval = 0
        for ticket in due {
            demand += ticket.unallocated ?? 0
            shortage = max(shortage, demand - bookings.availableSeconds(in: available, before: ticket.cutoff))
        }
        return Risk(minimumShortage: shortage, overdue: overdue)
    }
}
