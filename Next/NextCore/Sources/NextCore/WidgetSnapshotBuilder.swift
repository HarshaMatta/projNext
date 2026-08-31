import Foundation

public struct SnapshotCategorySource: Equatable, Sendable {
    public let id: String
    public let name: String
    public let paletteIdentifier: String?

    public init(id: String, name: String, paletteIdentifier: String?) {
        self.id = id
        self.name = name
        self.paletteIdentifier = paletteIdentifier
    }
}

public struct SnapshotTaskSource: Equatable, Sendable {
    public let id: String
    public let title: String
    public let categoryID: String
    public let scheduledDate: String?
    public let startMinute: Int?
    public let endMinute: Int?
    public let isComplete: Bool

    public init(
        id: String,
        title: String,
        categoryID: String,
        scheduledDate: String?,
        startMinute: Int?,
        endMinute: Int?,
        isComplete: Bool
    ) {
        self.id = id
        self.title = title
        self.categoryID = categoryID
        self.scheduledDate = scheduledDate
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.isComplete = isComplete
    }
}

public struct WidgetSnapshotBuilder: Sendable {
    public init() {}

    public func makeSnapshot(
        categories categorySources: [SnapshotCategorySource],
        tasks: [SnapshotTaskSource],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        let formatter = Self.dateFormatter(calendar: calendar)
        let todayStart = calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let todayID = formatter.string(from: todayStart)
        let tomorrowID = formatter.string(from: tomorrowStart)
        let includedDays = Set([todayID, tomorrowID])

        var sources = categorySources
        if !sources.contains(where: { $0.id == "general" }) {
            sources.insert(SnapshotCategorySource(id: "general", name: "Inbox", paletteIdentifier: nil), at: 0)
        }
        let uniqueSources = sources.reduce(into: [String: SnapshotCategorySource]()) { partial, source in
            partial[source.id] = source
        }

        let categories = uniqueSources.values
            .map { source in
                let pair = CategoryColors.pair(for: source.paletteIdentifier)
                return WidgetCategory(
                    id: source.id,
                    name: source.name,
                    lightColorHex: pair.light,
                    darkColorHex: pair.dark,
                    openCount: tasks.count { $0.categoryID == source.id && !$0.isComplete }
                )
            }
            .sorted {
                if $0.id == "general" { return true }
                if $1.id == "general" { return false }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }

        let todayTasks = tasks
            .filter { $0.scheduledDate == todayID && !$0.isComplete }
            .sorted(by: Self.taskSort)
            .map {
                WidgetTask(
                    id: $0.id,
                    title: $0.title,
                    categoryID: $0.categoryID,
                    isComplete: $0.isComplete,
                    dueDate: Self.date(dayID: todayID, minute: $0.startMinute, formatter: formatter, calendar: calendar)
                )
            }

        let scheduledSources = tasks.filter {
            guard let day = $0.scheduledDate,
                  includedDays.contains(day),
                  let start = $0.startMinute,
                  let end = $0.endMinute
            else { return false }
            return start >= 0 && end > start && end <= 24 * 60
        }
        let totalsByDay = Dictionary(grouping: scheduledSources, by: { $0.scheduledDate ?? "" })
            .mapValues { dayTasks in
                dayTasks.reduce(0) { $0 + max(0, ($1.endMinute ?? 0) - ($1.startMinute ?? 0)) }
            }

        let scheduleBlocks = scheduledSources.compactMap { source -> WidgetScheduleBlock? in
            guard let day = source.scheduledDate,
                  let startMinute = source.startMinute,
                  let endMinute = source.endMinute,
                  let start = Self.date(dayID: day, minute: startMinute, formatter: formatter, calendar: calendar),
                  let end = Self.date(dayID: day, minute: endMinute, formatter: formatter, calendar: calendar)
            else { return nil }
            let duration = endMinute - startMinute
            let total = max(totalsByDay[day] ?? duration, 1)
            return WidgetScheduleBlock(
                id: source.id,
                title: source.title,
                categoryID: source.categoryID,
                dayIdentifier: day,
                startTime: start,
                endTime: end,
                stripFraction: Double(duration) / Double(total),
                isComplete: source.isComplete
            )
        }
        .sorted {
            if $0.startTime != $1.startTime { return $0.startTime < $1.startTime }
            return $0.id < $1.id
        }

        return WidgetSnapshot(
            generatedAt: now,
            categories: categories,
            todayTasks: todayTasks,
            scheduleBlocks: scheduleBlocks,
            completionRing: WidgetCompletionStats(
                completed: tasks.count(where: \.isComplete),
                total: tasks.count
            )
        )
    }

    private static func taskSort(_ lhs: SnapshotTaskSource, _ rhs: SnapshotTaskSource) -> Bool {
        if lhs.categoryID != rhs.categoryID { return lhs.categoryID < rhs.categoryID }
        if lhs.startMinute != rhs.startMinute { return (lhs.startMinute ?? Int.max) < (rhs.startMinute ?? Int.max) }
        return lhs.id < rhs.id
    }

    private static func dateFormatter(calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private static func date(
        dayID: String,
        minute: Int?,
        formatter: DateFormatter,
        calendar: Calendar
    ) -> Date? {
        guard let day = formatter.date(from: dayID) else { return nil }
        guard let minute else { return day }
        return calendar.date(byAdding: .minute, value: minute, to: calendar.startOfDay(for: day))
    }
}
