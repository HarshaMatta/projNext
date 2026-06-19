import Foundation

nonisolated struct RolloverCoordinator: Sendable {
    private let parser: any MarkdownTaskParsing
    private let dateProvider: any DateProviding
    private let calendarProvider: any CalendarProviding

    init(
        parser: any MarkdownTaskParsing = MarkdownTaskParser(),
        dateProvider: any DateProviding = SystemDateProvider(),
        calendarProvider: any CalendarProviding = SystemCalendarProvider()
    ) {
        self.parser = parser
        self.dateProvider = dateProvider
        self.calendarProvider = calendarProvider
    }

    func pendingMutation(for task: TaskItem) -> ConflictSafeLineMutation? {
        guard !task.isCompletedCheckbox else { return nil }
        guard task.effectiveStatus != .completed else { return nil }
        guard let scheduledDate = task.scheduledDate else { return nil }

        let calendar = calendarProvider.calendar
        let today = calendar.startOfDay(for: dateProvider.now)
        let formatter = Self.dateFormatter(calendar: calendar)
        guard let taskDate = formatter.date(from: scheduledDate), taskDate < today else { return nil }

        var movedDate = taskDate
        var rolledCount = task.rolledCount ?? (task.isRolled ? 1 : 0)

        while movedDate < today {
            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: movedDate) else { break }
            movedDate = nextDate
            rolledCount += 1
        }

        var updatedLine = parser.upsertingToken(named: "date", value: formatter.string(from: movedDate), in: task.rawLine)
        updatedLine = parser.upsertingToken(named: "rolled", value: String(rolledCount), in: updatedLine)

        return ConflictSafeLineMutation(
            fileURL: task.sourceFileURL,
            lineNumber: task.sourceLineNumber,
            expectedLineHash: task.sourceLineHash,
            expectedModificationDate: task.sourceFileModificationDate,
            updatedLine: updatedLine
        )
    }

    func applySweep(
        tasks: [TaskItem],
        writeMutation: (ConflictSafeLineMutation) async throws -> ConflictSafeWriteResult
    ) async throws -> Bool {
        var didMutate = false

        for task in tasks {
            guard let mutation = pendingMutation(for: task) else { continue }
            switch try await writeMutation(mutation) {
            case .success:
                didMutate = true
            case .conflict:
                return true
            }
        }

        return didMutate
    }

    private static func dateFormatter(calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }
}
