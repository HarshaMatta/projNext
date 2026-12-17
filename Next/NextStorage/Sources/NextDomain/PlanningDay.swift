import Foundation

/// A written Gregorian day in the display zone. The end is exclusive, including on 23/25-hour days.
public struct PlanningDay: Sendable {
    public let date: DateOnly
    public let interval: DateInterval
    public let calendar: Calendar

    public init(_ date: DateOnly, timeZone: TimeZone) throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let parts = date.rawValue.split(separator: "-").compactMap { Int($0) }
        guard let noon = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
              cal.component(.day, from: noon) == parts[2],
              let bounds = cal.dateInterval(of: .day, for: noon) else {
            throw RepositoryError.invalidValue("local day")
        }
        self.date = date
        interval = bounds
        calendar = cal
    }

    public init(containing instant: Date, timeZone: TimeZone) throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let parts = cal.dateComponents([.year, .month, .day], from: instant)
        try self.init(DateOnly(String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)), timeZone: timeZone)
    }

    public func contains(_ due: DueValue?) -> Bool {
        switch due {
        case .date(let value): return value == date
        case .instant(let value): return interval.start <= value.date && value.date < interval.end
        case nil: return false
        }
    }

    /// No assumed zone for migrated wall-clock values. A resolved block can span several days.
    public func overlaps(_ timing: SessionTiming) -> Bool {
        switch timing {
        case .legacyLocalUnresolved(let local, _, _, _): return date == local
        case .resolved(let start, let end, _): return start.date < interval.end && end.date > interval.start
        }
    }

    public func includes(_ task: TaskProjection, sessions: [SessionProjection], includeUnscheduled: Bool = false) -> Bool {
        guard task.content.status == .open else { return false }
        return contains(task.content.due) || sessions.contains { overlaps($0.timing) }
            || (includeUnscheduled && task.content.due == nil && sessions.isEmpty)
    }

    /// Resolve local labels strictly. Foundation otherwise normalizes missing spring hours forward.
    public func instant(at minute: Int) -> Date? {
        guard (0...1440).contains(minute) else { return nil }
        if minute == 1440 { return interval.end }
        var parts = calendar.dateComponents([.year, .month, .day], from: interval.start)
        parts.hour = minute / 60
        parts.minute = minute % 60
        guard let instant = calendar.date(from: parts),
              calendar.component(.hour, from: instant) == parts.hour,
              calendar.component(.minute, from: instant) == parts.minute else { return nil }
        return instant
    }

    public func minute(_ value: Date, roundUp: Bool = false) -> Int {
        if value <= interval.start { return 0 }
        if value >= interval.end { return 1440 }
        let fields = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: value)
        let extra = roundUp && (fields.second != 0 || fields.nanosecond != 0) ? 1 : 0
        return fields.hour! * 60 + fields.minute! + extra
    }

    /// The minute grid cannot distinguish repeated times. Keep automatic suggestions
    /// out of ambiguous or missing minutes while preserving usable time on either side.
    var clockChangeMinutes: Range<Int>? {
        guard let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: interval.start),
              change < interval.end else { return nil }
        let before = minute(change.addingTimeInterval(-1), roundUp: true)
        let after = minute(change)
        return before == after ? nil : min(before, after)..<max(before, after)
    }

    /// Cover both copies of repeated wall-clock minutes when a booking crosses a fall-back.
    func busyMinutes(_ timing: SessionTiming) -> Range<Int>? {
        guard overlaps(timing) else { return nil }
        switch timing {
        case .legacyLocalUnresolved(_, let start, let end, _):
            return Int(start)..<Int(end)
        case let .resolved(start, end, _):
            guard start.date < end.date else { return nil }
            return busyMinutes(in: DateInterval(start: start.date, end: end.date))
        }
    }

    func busyMinutes(in busy: DateInterval) -> Range<Int>? {
        guard busy.start < interval.end, busy.end > interval.start else { return nil }
        var lower = minute(busy.start)
        var upper = minute(busy.end, roundUp: true)
        if let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: interval.start),
           change < interval.end, busy.start < change, busy.end >= change {
            lower = min(lower, minute(change))
            upper = max(upper, minute(change.addingTimeInterval(-1), roundUp: true))
        }
        return lower < upper ? lower..<upper : nil
    }
}

public extension ScheduleProjection {
    /// The all-days view includes history. A selected day shows each open commitment at
    /// its own time, independent of the display order of the other sessions on its task.
    func agenda(on day: PlanningDay? = nil, openTaskIDs: Set<DomainID>, timeZone: TimeZone,
                includeRetainedSessions: Bool = false) -> ScheduleProjection {
        var blocks: [(session: SessionProjection, start: Date)] = []
        for session in sessions {
            if let day, (!includeRetainedSessions && !openTaskIDs.contains(session.taskId)) || !day.overlaps(session.timing) { continue }
            switch session.timing {
            case let .resolved(start, _, _): blocks.append((session, start.date))
            case .legacyLocalUnresolved: blocks.append((session, .distantFuture))
            }
        }
        blocks.sort { lhs, rhs in
            if lhs.start == rhs.start { return lhs.session.id < rhs.session.id }
            return lhs.start < rhs.start
        }
        var dueItems: [(deadline: DeadlineProjection, cutoff: Date)] = []
        for item in deadlines {
            if let day, !openTaskIDs.contains(item.taskId) || !day.contains(item.due) { continue }
            let cutoff = try? SchedulingConstraintSolverV2.deadline(item.due, in: day?.calendar.timeZone ?? timeZone)
            dueItems.append((item, cutoff ?? .distantFuture))
        }
        dueItems.sort { lhs, rhs in
            if lhs.cutoff == rhs.cutoff { return lhs.deadline.taskId < rhs.deadline.taskId }
            return lhs.cutoff < rhs.cutoff
        }
        return ScheduleProjection(deadlines: dueItems.map(\.deadline), sessions: blocks.map(\.session))
    }
}
