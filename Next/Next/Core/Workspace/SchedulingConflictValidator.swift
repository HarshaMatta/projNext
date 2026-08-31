import Foundation

nonisolated struct SchedulingPlacement: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let date: String
    let interval: TimeIntervalBlock

    init(id: String, title: String, date: String, interval: TimeIntervalBlock) {
        self.id = id
        self.title = title
        self.date = date
        self.interval = interval
    }
}

nonisolated struct SchedulingConflictIssue: Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case invalidDate
        case inactiveDay
        case busyOrProtectedTime
    }

    let placement: SchedulingPlacement
    let reason: Reason

    var message: String {
        switch reason {
        case .invalidDate:
            "\(placement.title) has an invalid schedule date."
        case .inactiveDay:
            "\(placement.title) is scheduled on an inactive working day (\(placement.date))."
        case .busyOrProtectedTime:
            "\(placement.title) at \(placement.date) \(placement.interval.rawValue) conflicts with busy or protected time."
        }
    }
}

nonisolated enum SchedulingConflictValidator {
    static func validate(
        _ placements: [SchedulingPlacement],
        existingSchedule: [String: [ScheduleBlock]],
        availability: AvailabilityModel
    ) -> [SchedulingConflictIssue] {
        var schedule = existingSchedule
        var issues: [SchedulingConflictIssue] = []
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: availability.defaultTimeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"

        for placement in placements {
            guard let date = formatter.date(from: placement.date) else {
                issues.append(.init(placement: placement, reason: .invalidDate))
                continue
            }
            let weekday = formatter.calendar.component(.weekday, from: date)
            guard availability.activeWeekdayIndexes.contains(weekday) else {
                issues.append(.init(placement: placement, reason: .inactiveDay))
                continue
            }

            let start = placement.interval.startHour * 60 + placement.interval.startMinute
            let end = placement.interval.endHour * 60 + placement.interval.endMinute
            let freeWindows = availability.freeTimeWindows(
                existingBlocks: schedule[placement.date] ?? []
            )
            guard freeWindows.contains(where: { start >= $0.start && end <= $0.end }) else {
                issues.append(.init(placement: placement, reason: .busyOrProtectedTime))
                continue
            }

            schedule[placement.date, default: []].append(
                ScheduleBlock(
                    id: "proposal-\(placement.id)",
                    title: placement.title,
                    interval: placement.interval,
                    palette: .slate,
                    isCompleted: false,
                    isGhost: true
                )
            )
        }
        return issues
    }
}
