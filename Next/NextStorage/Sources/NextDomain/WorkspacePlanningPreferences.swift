import Foundation

public struct WorkspacePlanningPreferences: Codable, Equatable, Sendable {
    public struct Hours: Codable, Equatable, Sendable {
        public var start: Int
        public var end: Int

        public init(start: Int, end: Int) { self.start = start; self.end = end }
        public var valid: Bool { (0..<1440).contains(start) && (1...1440).contains(end) && start < end }
    }

    public struct DateOverride: Codable, Equatable, Sendable, Identifiable {
        public let date: DateOnly
        /// A nil range explicitly closes this date.
        public var hours: Hours?
        public var id: DateOnly { date }

        public init(date: DateOnly, hours: Hours?) { self.date = date; self.hours = hours }
    }

    public var hours = Hours(start: 9 * 60, end: 17 * 60)
    public var protectedBreak: Hours? = Hours(start: 12 * 60, end: 13 * 60)
    public var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    public var timeZoneIdentifier: String?
    public var overrides: [DateOverride] = []
    public var externalCalendar = false

    public init() {}

    public var valid: Bool {
        hours.valid && (protectedBreak?.valid ?? true) && weekdays.isSubset(of: 1...7)
            && (timeZoneIdentifier.map { TimeZone(identifier: $0) != nil } ?? true)
            && Set(overrides.map(\.date)).count == overrides.count
            && overrides.allSatisfy { $0.hours?.valid ?? true }
    }

    public func timeZone(device: TimeZone = .current) -> TimeZone {
        timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? device
    }

    public func openings(days: Int, starting anchor: Date, noEarlierThan minimum: Date, deviceZone: TimeZone = .current) -> [DateInterval] {
        guard valid, days > 0 else { return [] }
        let zone = timeZone(device: deviceZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: max(anchor, minimum))
        let exceptions = Dictionary(uniqueKeysWithValues: overrides.map { ($0.date, $0) })
        return (0..<min(days, 31)).flatMap { index -> [DateInterval] in
            guard let startDay = calendar.date(byAdding: .day, value: index, to: today),
                  let day = try? PlanningDay(containing: startDay, timeZone: zone) else { return [] }
            let range: Hours
            if let exception = exceptions[day.date] {
                guard let custom = exception.hours else { return [] }
                range = custom
            } else {
                guard weekdays.contains(calendar.component(.weekday, from: startDay)) else { return [] }
                range = hours
            }
            let schedule = AvailabilitySchedule(workStartMinute: range.start, workEndMinute: range.end,
                lunchStartMinute: protectedBreak?.start, lunchEndMinute: protectedBreak?.end, defaultTimeZoneIdentifier: zone.identifier)
            return schedule.freeTimeWindows(on: day.date, existingSessions: []).compactMap { startMinute, endMinute in
                guard let start = day.instant(at: startMinute) else { return nil }
                let end = start.addingTimeInterval(Double(endMinute - startMinute) * 60)
                let startTime = max(start, minimum)
                guard startTime < end, end <= day.interval.end else { return nil }
                return DateInterval(start: startTime, end: end)
            }
        }
    }
}
