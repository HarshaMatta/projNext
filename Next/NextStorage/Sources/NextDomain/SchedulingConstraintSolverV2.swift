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
        existingSessions: [SessionProjection]
    ) -> [(start: Int, end: Int)] {
        let workStart = workStartMinute
        let workEnd = workEndMinute
        guard workEnd > workStart else { return [] }

        var busyRanges: [(start: Int, end: Int)] = []

        // Lunch block
        if let lunchStart = lunchStartMinute, let lunchEnd = lunchEndMinute, lunchEnd > lunchStart {
            if lunchEnd > workStart && lunchStart < workEnd {
                busyRanges.append((start: max(workStart, lunchStart), end: min(workEnd, lunchEnd)))
            }
        }

        // Protected windows
        for window in protectedWindows where window.endMinutes > window.startMinutes {
            if window.endMinutes > workStart && window.startMinutes < workEnd {
                busyRanges.append((start: max(workStart, window.startMinutes), end: min(workEnd, window.endMinutes)))
            }
        }

        // Existing sessions on this date
        let timeZone = TimeZone(identifier: defaultTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        for session in existingSessions {
            switch session.timing {
            case let .resolved(startAt, endAt, _):
                let sessionComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: startAt.date)
                let endComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: endAt.date)
                let sessionDateStr = String(format: "%04d-%02d-%02d", sessionComps.year ?? 0, sessionComps.month ?? 0, sessionComps.day ?? 0)
                if sessionDateStr == date.rawValue {
                    let startMin = (sessionComps.hour ?? 0) * 60 + (sessionComps.minute ?? 0)
                    let endMin = (endComps.hour ?? 0) * 60 + (endComps.minute ?? 0)
                    busyRanges.append((start: max(workStart, startMin), end: min(workEnd, endMin)))
                }
            case let .legacyLocalUnresolved(localDate, startMinute, endMinute, _):
                if localDate == date {
                    busyRanges.append((start: max(workStart, Int(startMinute)), end: min(workEnd, Int(endMinute))))
                }
            }
        }

        busyRanges.sort { $0.start < $1.start }
        var mergedBusy: [(start: Int, end: Int)] = []
        for range in busyRanges {
            if let last = mergedBusy.last, range.start <= last.end {
                mergedBusy[mergedBusy.count - 1] = (start: last.start, end: max(last.end, range.end))
            } else {
                mergedBusy.append(range)
            }
        }

        var freeRanges: [(start: Int, end: Int)] = []
        var current = workStart
        for busy in mergedBusy {
            if busy.start > current {
                freeRanges.append((start: current, end: busy.start))
            }
            current = max(current, busy.end)
        }
        if current < workEnd {
            freeRanges.append((start: current, end: workEnd))
        }

        return freeRanges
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
        maximumTasks: Int? = nil
    ) throws -> [SessionPlacementProposal] {
        let timeZone = TimeZone(identifier: availability.defaultTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let targetDateStrings = Set(targetDates.map(\.rawValue))
        let tasksWithExistingSessionsOnTargetDates = Set(existingSessions.compactMap { session -> DomainID? in
            switch session.timing {
            case let .resolved(startAt, _, _):
                let comps = calendar.dateComponents([.year, .month, .day], from: startAt.date)
                let dateStr = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
                return targetDateStrings.contains(dateStr) ? session.taskId : nil
            case let .legacyLocalUnresolved(localDate, _, _, _):
                return targetDateStrings.contains(localDate.rawValue) ? session.taskId : nil
            }
        })

        let eligibleTasks = tasks.filter { task in
            task.content.status == .open &&
            !tasksWithExistingSessionsOnTargetDates.contains(task.id) &&
            (projectFilter == nil || task.content.projectId == projectFilter)
        }

        let sortedTasks = prioritizedTasks(eligibleTasks)
        let limit = maximumTasks.map { max(0, $0) }
        guard limit != 0 else { return [] }

        var proposals: [SessionPlacementProposal] = []
        var scheduledSessions = existingSessions

        for task in sortedTasks {
            if let limit, proposals.count >= limit { break }
            let durationMinutes: Int
            if let estimate = task.content.estimateSeconds, estimate > 0 {
                durationMinutes = max(15, Int(estimate / 60))
            } else {
                durationMinutes = 30
            }

            var scheduled = false
            for date in targetDates {
                guard !scheduled else { break }
                guard isActiveDate(date, availability: availability, calendar: calendar) else { continue }

                let freeWindows = availability.freeTimeWindows(on: date, existingSessions: scheduledSessions)

                for window in freeWindows {
                    let capacity = window.end - window.start
                    if capacity >= durationMinutes {
                        let slotStart = window.start
                        let slotEnd = slotStart + durationMinutes

                        let parts = date.rawValue.split(separator: "-").compactMap { Int($0) }
                        var startComps = DateComponents()
                        startComps.year = parts[0]; startComps.month = parts[1]; startComps.day = parts[2]
                        startComps.hour = slotStart / 60; startComps.minute = slotStart % 60; startComps.second = 0
                        startComps.timeZone = timeZone

                        var endComps = DateComponents()
                        endComps.year = parts[0]; endComps.month = parts[1]; endComps.day = parts[2]
                        endComps.hour = slotEnd / 60; endComps.minute = slotEnd % 60; endComps.second = 0
                        endComps.timeZone = timeZone

                        guard let startDate = calendar.date(from: startComps),
                              let endDate = calendar.date(from: endComps) else { continue }

                        let isoFormatter = ISO8601DateFormatter()
                        isoFormatter.timeZone = timeZone
                        isoFormatter.formatOptions = [.withInternetDateTime]

                        let startInstant = try Instant(isoFormatter.string(from: startDate))
                        let endInstant = try Instant(isoFormatter.string(from: endDate))

                        let timing = SessionTiming.resolved(
                            startAt: startInstant,
                            endAt: endInstant,
                            timeZoneId: availability.defaultTimeZoneIdentifier
                        )

                        let proposal = SessionPlacementProposal(
                            taskId: task.id,
                            taskTitle: task.content.title,
                            date: date,
                            startMinute: slotStart,
                            endMinute: slotEnd,
                            timing: timing
                        )
                        proposals.append(proposal)

                        let pseudoSession = SessionProjection(
                            id: try DomainID("proposal-\(task.id.rawValue)"),
                            taskId: task.id,
                            timing: timing,
                            pendingState: nil,
                            localActionStatus: nil,
                            importProvenance: nil
                        )
                        scheduledSessions.append(pseudoSession)
                        scheduled = true
                        break
                    }
                }
            }
        }

        return proposals
    }

    public static func prioritizedTasks(_ tasks: [TaskProjection]) -> [TaskProjection] {
        tasks.sorted { lhs, rhs in
            let lhsDeadline = lhs.content.due.map(deadlineSortKey) ?? "9999-12-31"
            let rhsDeadline = rhs.content.due.map(deadlineSortKey) ?? "9999-12-31"
            if lhsDeadline != rhsDeadline { return lhsDeadline < rhsDeadline }

            let lhsPriority = priorityRank(lhs.content.priority)
            let rhsPriority = priorityRank(rhs.content.priority)
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }

            let lhsEst = lhs.content.estimateSeconds ?? 0
            let rhsEst = rhs.content.estimateSeconds ?? 0
            if lhsEst != rhsEst { return lhsEst > rhsEst }

            return lhs.content.sortKey == rhs.content.sortKey ? lhs.id < rhs.id : lhs.content.sortKey < rhs.content.sortKey
        }
    }

    private static func deadlineSortKey(_ due: DueValue) -> String {
        switch due {
        case let .date(d): return d.rawValue
        case let .instant(i): return i.rawValue
        }
    }

    private static func priorityRank(_ priority: Priority?) -> Int {
        switch priority {
        case .p1: return 1
        case .p2: return 2
        case .p3: return 3
        case .p4: return 4
        case nil: return 5
        }
    }

    private static func isActiveDate(_ date: DateOnly, availability: AvailabilitySchedule, calendar: Calendar) -> Bool {
        let parts = date.rawValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        guard let d = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return false }
        return availability.activeWeekdayIndexes.contains(calendar.component(.weekday, from: d))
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
