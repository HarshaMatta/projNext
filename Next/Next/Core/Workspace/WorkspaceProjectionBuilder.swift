import Foundation

nonisolated struct WorkspaceProjection: Sendable {
    let projectTaskGroups: [ProjectTaskGroup]
    let tasksByID: [TaskItem.ID: TaskItem]
    let scheduledBlocksByDate: [String: [ScheduleBlock]]
    let stagingTasksByDateIndex: [String: [TaskItem]]
    let stagingBacklogTasks: [TaskItem]
    let cachedStagingGroups: [StagingTaskGroup]
}

@MainActor
struct WorkspaceProjectionBuilder: Sendable {
    private let calendarProvider: any CalendarProviding
    private let dateProvider: any DateProviding

    nonisolated init(
        calendarProvider: any CalendarProviding = SystemCalendarProvider(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.calendarProvider = calendarProvider
        self.dateProvider = dateProvider
    }

    func build(from tasks: [TaskItem], knownProjectTitles: [String] = []) -> WorkspaceProjection {
        let sortedCandidates = tasks.sorted(by: taskSortComparator)
        var seenTaskIDs = Set<TaskItem.ID>()
        let sortedTasks = sortedCandidates.filter { seenTaskIDs.insert($0.id).inserted }
        let tasksByID = sortedTasks.reduce(into: [TaskItem.ID: TaskItem]()) {
            $0[$1.id] = $1
        }

        let groupedTasks = Dictionary(grouping: sortedTasks, by: \.projectTitle)
        var allTitles = Set(groupedTasks.keys)
        allTitles.formUnion(knownProjectTitles)
        let orderedGroupTitles = allTitles.sorted { lhs, rhs in
            if lhs == "General" { return true }
            if rhs == "General" { return false }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }

        let projectTaskGroups = orderedGroupTitles.map { title in
            ProjectTaskGroup(id: title, title: title, tasks: groupedTasks[title] ?? [])
        }

        var scheduledBlocksByDate: [String: [ScheduleBlock]] = [:]
        var stagingTasksByDateIndex: [String: [TaskItem]] = [:]
        var stagingBacklogTasks: [TaskItem] = []

        for task in sortedTasks {
            if let date = task.scheduledDate, let interval = task.scheduledTimeBlock {
                scheduledBlocksByDate[date, default: []].append(makeScheduleBlock(for: task, interval: interval))
            } else if task.effectiveStatus == .completed {
                continue
            } else if let date = task.scheduledDate {
                stagingTasksByDateIndex[date, default: []].append(task)
            } else {
                stagingBacklogTasks.append(task)
            }
        }

        return WorkspaceProjection(
            projectTaskGroups: projectTaskGroups,
            tasksByID: tasksByID,
            scheduledBlocksByDate: scheduledBlocksByDate,
            stagingTasksByDateIndex: stagingTasksByDateIndex,
            stagingBacklogTasks: stagingBacklogTasks,
            cachedStagingGroups: makeStagingGroups(
                stagingBacklogTasks: stagingBacklogTasks,
                stagingTasksByDateIndex: stagingTasksByDateIndex,
                visibleDates: defaultStagingVisibleDates()
            )
        )
    }

    func projectTitles(from routes: [ProjectVaultRoute]) -> [String] {
        routes.map(\.title).sorted()
    }

    func makeStagingGroups(
        stagingBacklogTasks: [TaskItem],
        stagingTasksByDateIndex: [String: [TaskItem]],
        visibleDates: [String]
    ) -> [StagingTaskGroup] {
        let visibleDateSet = Set(visibleDates)
        var groups: [StagingTaskGroup] = []

        if !stagingBacklogTasks.isEmpty {
            groups.append(StagingTaskGroup(header: StagingTaskGroup.backlogHeader, tasks: stagingBacklogTasks))
        }

        groups.append(contentsOf: visibleDates.enumerated().compactMap { index, date in
            let tasks = stagingTasksByDateIndex[date] ?? []
            guard !tasks.isEmpty else { return nil }
            return StagingTaskGroup(header: StagingTaskGroup.header(for: index), tasks: tasks)
        })

        let laterDates = stagingTasksByDateIndex.keys
            .filter { !visibleDateSet.contains($0) }
            .sorted()

        groups.append(contentsOf: laterDates.compactMap { date in
            let tasks = stagingTasksByDateIndex[date] ?? []
            guard !tasks.isEmpty else { return nil }
            return StagingTaskGroup(header: StagingTaskGroup.laterHeader(for: date), tasks: tasks)
        })

        return groups
    }

    func defaultStagingVisibleDates() -> [String] {
        let calendar = calendarProvider.calendar
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: dateProvider.now)

        return (0..<3).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return formatter.string(from: date)
        }
    }

    private func taskSortComparator(lhs: TaskItem, rhs: TaskItem) -> Bool {
        let lhsRank = taskSortRank(for: lhs)
        let rhsRank = taskSortRank(for: rhs)

        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }

        let lhsPriorityRank = lhs.priority?.rank ?? Int.max
        let rhsPriorityRank = rhs.priority?.rank ?? Int.max
        if lhsPriorityRank != rhsPriorityRank {
            return lhsPriorityRank < rhsPriorityRank
        }

        if lhsRank == 1 || lhsRank == 2 {
            if lhs.scheduledDate != rhs.scheduledDate {
                return (lhs.scheduledDate ?? "") < (rhs.scheduledDate ?? "")
            }

            if lhs.scheduledTimeWindow != rhs.scheduledTimeWindow {
                return (lhs.scheduledTimeWindow ?? "") < (rhs.scheduledTimeWindow ?? "")
            }
        }

        let lhsPath = lhs.sourceFileURL.standardizedFileURL.path
        let rhsPath = rhs.sourceFileURL.standardizedFileURL.path
        if lhsPath != rhsPath {
            return lhsPath < rhsPath
        }

        if lhs.sourceLineNumber != rhs.sourceLineNumber {
            return lhs.sourceLineNumber < rhs.sourceLineNumber
        }

        if lhs.displayDescription != rhs.displayDescription {
            return lhs.displayDescription < rhs.displayDescription
        }

        return lhs.id < rhs.id
    }

    private func taskSortRank(for task: TaskItem) -> Int {
        if task.isCompleted {
            return 3
        }

        if task.effectiveStatus == .scheduled, task.scheduledDate != nil, task.scheduledTimeWindow != nil {
            return 2
        }

        if task.scheduledDate != nil {
            return 1
        }

        return 0
    }

    private func makeScheduleBlock(for task: TaskItem, interval: TimeIntervalBlock) -> ScheduleBlock {
        let paletteKey = projectPaletteKey(for: task)

        return ScheduleBlock(
            id: task.id,
            title: scheduleTitle(for: task),
            interval: interval,
            palette: ProjectAccentCatalog.shared.palette(for: paletteKey),
            isCompleted: task.isCompleted,
            isGhost: false
        )
    }

    private func projectPaletteKey(for task: TaskItem) -> String {
        guard task.isGeneralTask, let namespace = bracketedNamespace(in: task.rawLine) else {
            return task.projectTitle
        }

        return namespace
    }

    private func scheduleTitle(for task: TaskItem) -> String {
        guard task.isGeneralTask else { return task.displayDescription }
        let pattern = #"\s*\[[A-Za-z0-9][A-Za-z0-9._-]*\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return task.displayDescription }

        return regex
            .stringByReplacingMatches(in: task.displayDescription, range: task.displayDescription.nsRange, withTemplate: "")
            .normalizedWhitespace()
    }

    private func bracketedNamespace(in rawLine: String) -> String? {
        let pattern = #"\[([A-Za-z0-9][A-Za-z0-9._-]*)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
        guard let match = regex.firstMatch(in: rawLine, range: range),
              let namespaceRange = Range(match.range(at: 1), in: rawLine) else {
            return nil
        }

        return String(rawLine[namespaceRange])
    }
}
