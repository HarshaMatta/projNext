import Foundation

public struct AvailabilitySchedule: Hashable, Codable, Sendable {
    public struct ProtectedWindow: Hashable, Codable, Sendable {
        public var startMinutes: Int
        public var endMinutes: Int
        public init(startMinutes: Int, endMinutes: Int) {
            self.startMinutes = startMinutes
            self.endMinutes = endMinutes
        }
    }

    public var workStartMinute: Int
    public var workEndMinute: Int
    public var lunchStartMinute: Int?
    public var lunchEndMinute: Int?
    public var activeWeekdayIndexes: Set<Int> // Mon=2, Tue=3, Wed=4, Thu=5, Fri=6, Sat=7, Sun=1 in Gregorian
    public var protectedWindows: [ProtectedWindow]
    public var defaultTimeZoneIdentifier: String

    public static let `default` = AvailabilitySchedule(
        workStartMinute: 9 * 60,
        workEndMinute: 17 * 60,
        lunchStartMinute: 12 * 60,
        lunchEndMinute: 13 * 60,
        activeWeekdayIndexes: [2, 3, 4, 5, 6],
        protectedWindows: [],
        defaultTimeZoneIdentifier: "UTC"
    )

    public init(
        workStartMinute: Int = 9 * 60,
        workEndMinute: Int = 17 * 60,
        lunchStartMinute: Int? = 12 * 60,
        lunchEndMinute: Int? = 13 * 60,
        activeWeekdayIndexes: Set<Int> = [2, 3, 4, 5, 6],
        protectedWindows: [ProtectedWindow] = [],
        defaultTimeZoneIdentifier: String = "UTC"
    ) {
        self.workStartMinute = workStartMinute
        self.workEndMinute = workEndMinute
        self.lunchStartMinute = lunchStartMinute
        self.lunchEndMinute = lunchEndMinute
        self.activeWeekdayIndexes = activeWeekdayIndexes
        self.protectedWindows = protectedWindows
        self.defaultTimeZoneIdentifier = defaultTimeZoneIdentifier
    }

    /// Computes available unblocked time slots (in minutes since midnight) for a given date.
    public func freeTimeWindows(
        on date: DateOnly,
        existingSessions: [SessionProjection],
        openings: [Range<Int>]? = nil
    ) -> [(start: Int, end: Int)] {
        guard (0...1440).contains(workStartMinute), (0...1440).contains(workEndMinute),
              workStartMinute < workEndMinute,
              let zone = TimeZone(identifier: defaultTimeZoneIdentifier),
              let day = try? PlanningDay(date, timeZone: zone) else { return [] }

        let work = workStartMinute..<workEndMinute
        var busy = existingSessions.compactMap { day.busyMinutes($0.timing) }
        if let change = day.clockChangeMinutes { busy.append(change) }
        if let start = lunchStartMinute, let end = lunchEndMinute, start < end {
            busy.append(start..<end)
        }
        for window in protectedWindows where window.startMinutes < window.endMinutes {
            busy.append(window.startMinutes..<window.endMinutes)
        }

        // The complement of the union is protected. Overlapping inputs never add capacity.
        if let openings {
            var cursor = work.lowerBound
            for range in openings.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.overlaps(work) {
                let clipped = range.clamped(to: work)
                if clipped.lowerBound > cursor { busy.append(cursor..<clipped.lowerBound) }
                cursor = max(cursor, clipped.upperBound)
            }
            if cursor < work.upperBound { busy.append(cursor..<work.upperBound) }
        }
        var free: [(start: Int, end: Int)] = []
        var cursor = work.lowerBound
        for range in busy.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.overlaps(work) {
            let clipped = range.clamped(to: work)
            if clipped.lowerBound > cursor { free.append((cursor, clipped.lowerBound)) }
            cursor = max(cursor, clipped.upperBound)
        }
        if cursor < work.upperBound { free.append((cursor, work.upperBound)) }
        return free
    }
}

public struct SessionPlacementProposal: Equatable, Sendable {
    public let taskId: DomainID
    public let taskTitle: String
    public let date: DateOnly
    public let startMinute: Int
    public let endMinute: Int
    public let timing: SessionTiming

    public init(
        taskId: DomainID,
        taskTitle: String,
        date: DateOnly,
        startMinute: Int,
        endMinute: Int,
        timing: SessionTiming
    ) {
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.date = date
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.timing = timing
    }
}

public enum SchedulingConstraintSolverV2 {
    public static func proposeSchedule(
        tasks: [TaskProjection],
        existingSessions: [SessionProjection],
        targetDates: [DateOnly],
        availability: AvailabilitySchedule = .default,
        projectFilter: DomainID? = nil,
        maximumTasks: Int? = nil,
        notBefore: Date? = nil,
        blockLimit: Int? = nil,
        openings: [DateOnly: [Range<Int>]]? = nil,
        splitWork: Bool = false
    ) throws -> [SessionPlacementProposal] {
        guard let zone = TimeZone(identifier: availability.defaultTimeZoneIdentifier) else {
            throw RepositoryError.invalidValue("time zone")
        }
        let days = try Set(targetDates).sorted { $0.rawValue < $1.rawValue }.map { try PlanningDay($0, timeZone: zone) }
        guard let first = days.first else { return [] }
        let now = notBefore ?? first.interval.start
        let limit = max(0, maximumTasks ?? tasks.count)
        let bookings = Dictionary(grouping: existingSessions, by: \.taskId)
        let candidates = tasks.filter {
            $0.content.status == .open && (projectFilter == nil || $0.content.projectId == projectFilter)
        }
        // Protect deadlines inside the selected horizon, even if earlier days' time is
        // needed to finish them. Distant deadlines with plenty of slack wait behind priority.
        var outstanding: [DomainID: Int] = [:]
        var cutoffs: [DomainID: Date] = [:]
        for task in candidates {
            let cutoff = try deadline(task.content.due, in: zone)
            cutoffs[task.id] = cutoff
            let needed = minutesToPlace(task, sessions: bookings[task.id] ?? [], now: now, cutoff: cutoff)
            outstanding[task.id] = min(needed, blockLimit ?? needed)
        }
        var proposals: [SessionPlacementProposal] = []
        var selected = Set<DomainID>()
        var dayGaps: [(day: PlanningDay, gaps: [(start: Int, end: Int)])] = []
        for day in days where day.interval.end > now {
            guard availability.activeWeekdayIndexes.contains(day.calendar.component(.weekday, from: day.interval.start)) else { continue }
            let gaps = availability.freeTimeWindows(on: day.date, existingSessions: existingSessions,
                openings: openings.map { $0[day.date] ?? [] })
            dayGaps.append((day, gaps))
        }
        for index in dayGaps.indices {
            let day = dayGaps[index].day
            var gaps = dayGaps[index].gaps
            let earliest = day.minute(now, roundUp: true)
            let urgentOnDay = urgentTasksOnDay(
                dayIndex: index,
                dayGaps: dayGaps,
                candidates: candidates,
                outstanding: outstanding,
                cutoffs: cutoffs
            )
            let ordered = prioritizedTasks(candidates, on: day, urgentIDs: urgentOnDay)
            for task in ordered {
                guard selected.count < limit || selected.contains(task.id),
                      var needed = outstanding[task.id], needed > 0,
                      let cutoff = cutoffs[task.id], cutoff > max(now, day.interval.start) else { continue }
                let latest = day.minute(cutoff)
                for index in gaps.indices {
                    let start = max(earliest, gaps[index].start)
                    let room = min(latest, gaps[index].end) - start
                    guard room > 0 else { continue }
                    let canSplit = splitWork && task.content.estimateSeconds != nil
                    let minutes = canSplit ? min(needed, room) : needed
                    // Avoid tiny fragments unless they finish the work.
                    guard minutes <= room, minutes >= 15 || minutes == needed else { continue }
                    let end = start + minutes
                    // A gap may end exactly at a missing spring label. Its duration is
                    // still valid because freeTimeWindows removed transition minutes.
                    guard let from = day.instant(at: start), from >= now else { continue }
                    let to = from.addingTimeInterval(Double(minutes * 60))
                    guard to <= cutoff, to <= day.interval.end else { continue }
                    let timing = try SessionTiming.resolved(startAt: Instant(date: from),
                        endAt: Instant(date: to), timeZoneId: zone.identifier)
                    proposals.append(SessionPlacementProposal(taskId: task.id, taskTitle: task.content.title,
                        date: day.date, startMinute: start, endMinute: end, timing: timing))
                    gaps[index].start = end
                    selected.insert(task.id)
                    needed -= minutes
                    if needed == 0 { break }
                }
                outstanding[task.id] = needed
            }
        }
        return proposals
    }

    public static func deadline(_ due: DueValue?, in zone: TimeZone) throws -> Date {
        switch due {
        case .date(let date): return try PlanningDay(date, timeZone: zone).interval.end
        case .instant(let at): return at.date
        case nil: return .distantFuture
        }
    }

    /// Only the union of future bookings before the deadline counts. Time elapsed isn't progress.
    public static func minutesToPlace(_ task: TaskProjection, sessions: [SessionProjection], now: Date, cutoff: Date) -> Int {
        let intervals = sessions.compactMap { session -> Range<Date>? in
            guard session.taskId == task.id, case let .resolved(a, b, _) = session.timing else { return nil }
            let start = max(now, a.date), end = min(cutoff, b.date)
            return start < end ? start..<end : nil
        }.sorted { $0.lowerBound < $1.lowerBound }
        guard let estimate = task.content.estimateSeconds, estimate > 0 else {
            // A single labelled starter block is enough until the person estimates the work.
            return intervals.isEmpty ? 30 : 0
        }
        var cursor = now
        var booked: TimeInterval = 0
        for range in intervals where range.upperBound > cursor {
            booked += range.upperBound.timeIntervalSince(max(cursor, range.lowerBound))
            cursor = range.upperBound
        }
        return Int(ceil(max(0, Double(estimate) - booked) / 60))
    }

    /// Protect deadlines on the chosen day and any future deadline whose remaining
    /// slack cannot cover it without starting earlier.
    private static func urgentTasksOnDay(
        dayIndex: Int,
        dayGaps: [(day: PlanningDay, gaps: [(start: Int, end: Int)])],
        candidates: [TaskProjection],
        outstanding: [DomainID: Int],
        cutoffs: [DomainID: Date]
    ) -> Set<DomainID> {
        let day = dayGaps[dayIndex].day
        let horizonEnd = dayGaps.last?.day.interval.end ?? day.interval.end
        var urgent = Set<DomainID>()
        var laterDeadlines: [(id: DomainID, cutoff: Date, needed: Int)] = []
        for task in candidates {
            guard let needed = outstanding[task.id], needed > 0,
                  let cutoff = cutoffs[task.id] else { continue }
            if cutoff <= day.interval.end {
                urgent.insert(task.id)
            } else if cutoff <= horizonEnd {
                laterDeadlines.append((task.id, cutoff, needed))
            }
        }
        guard !laterDeadlines.isEmpty, dayIndex + 1 < dayGaps.count else { return urgent }
        laterDeadlines.sort { $0.cutoff < $1.cutoff }
        var cumulativeAfterDay = 0
        var seenIDs: [DomainID] = []
        for item in laterDeadlines {
            cumulativeAfterDay += item.needed
            seenIDs.append(item.id)
            let futureCapacity = dayGaps[(dayIndex + 1)...].reduce(0) { sum, entry in
                guard item.cutoff > entry.day.interval.start else { return sum }
                let limit = entry.day.minute(item.cutoff)
                return sum + entry.gaps.reduce(0) { gapSum, gap in
                    gapSum + max(0, min(limit, gap.end) - gap.start)
                }
            }
            if cumulativeAfterDay > futureCapacity {
                urgent.formUnion(seenIDs)
            }
        }
        return urgent
    }

    /// Protect deadlines on the chosen day. For later work, prefer importance over a distant date.
    public static func prioritizedTasks(
        _ tasks: [TaskProjection],
        on day: PlanningDay? = nil,
        urgentIDs: Set<DomainID>? = nil
    ) -> [TaskProjection] {
        let ranked = tasks.map { task in
            let due = (try? deadline(task.content.due, in: day?.calendar.timeZone ?? .gmt)) ?? .distantFuture
            let isUrgent = urgentIDs?.contains(task.id) ?? (due <= (day?.interval.end ?? .distantFuture))
            return (task: task, due: due, urgent: isUrgent)
        }
        return ranked.sorted { lhs, rhs in
            if lhs.urgent != rhs.urgent { return lhs.urgent }
            if lhs.urgent && lhs.due != rhs.due { return lhs.due < rhs.due }
            let left = lhs.task.content.priority?.rawValue ?? "P5"
            let right = rhs.task.content.priority?.rawValue ?? "P5"
            if left != right { return left < right }
            if lhs.due != rhs.due { return lhs.due < rhs.due }
            if lhs.task.content.sortKey != rhs.task.content.sortKey { return lhs.task.content.sortKey < rhs.task.content.sortKey }
            return lhs.task.id < rhs.task.id
        }.map(\.task)
    }
}

public struct SchedulingConflict: Equatable, Sendable {
    public enum ConflictReason: Equatable, Sendable {
        case inactiveDay
        case outsideWorkingHours
        case busyOrProtectedTime
    }

    public let proposal: SessionPlacementProposal
    public let reason: ConflictReason
    public let message: String

    public init(proposal: SessionPlacementProposal, reason: ConflictReason, message: String) {
        self.proposal = proposal
        self.reason = reason
        self.message = message
    }
}

public enum SchedulingConflictValidatorV2 {
    public static func validate(
        proposals: [SessionPlacementProposal],
        existingSessions: [SessionProjection],
        availability: AvailabilitySchedule = .default
    ) -> [SchedulingConflict] {
        var issues: [SchedulingConflict] = []
        var placedSessions = existingSessions
        let timeZone = TimeZone(identifier: availability.defaultTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        for proposal in proposals {
            let parts = proposal.date.rawValue.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let d = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
                  availability.activeWeekdayIndexes.contains(calendar.component(.weekday, from: d)) else {
                issues.append(SchedulingConflict(
                    proposal: proposal,
                    reason: .inactiveDay,
                    message: "\(proposal.taskTitle) is scheduled on an inactive day (\(proposal.date.rawValue))"
                ))
                continue
            }

            guard proposal.startMinute >= availability.workStartMinute,
                  proposal.endMinute <= availability.workEndMinute else {
                issues.append(SchedulingConflict(
                    proposal: proposal,
                    reason: .outsideWorkingHours,
                    message: "\(proposal.taskTitle) falls outside working hours"
                ))
                continue
            }

            let freeWindows = availability.freeTimeWindows(on: proposal.date, existingSessions: placedSessions)
            let fits = freeWindows.contains { proposal.startMinute >= $0.start && proposal.endMinute <= $0.end }
            guard fits else {
                issues.append(SchedulingConflict(
                    proposal: proposal,
                    reason: .busyOrProtectedTime,
                    message: "\(proposal.taskTitle) conflicts with busy or protected time"
                ))
                continue
            }

            let pseudo = SessionProjection(
                id: (try? DomainID("placed-\(proposal.taskId.rawValue)")) ?? proposal.taskId,
                taskId: proposal.taskId,
                timing: proposal.timing,
                pendingState: nil,
                localActionStatus: nil,
                importProvenance: nil
            )
            placedSessions.append(pseudo)
        }

        return issues
    }
}
