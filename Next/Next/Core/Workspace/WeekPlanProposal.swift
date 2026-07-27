import Foundation

/// A non-persistent review model for a proposed week. Mutating this value never
/// changes the vault; only `selectedRequests` reaches the transaction writer.
nonisolated struct WeekPlanProposal: Identifiable, Sendable {
    nonisolated struct Placement: Identifiable, Sendable {
        let id: String
        var request: BatchTaskMutationRequest
        var isIncluded: Bool

        init(request: BatchTaskMutationRequest, isIncluded: Bool = true) {
            self.id = request.task.id
            self.request = request
            self.isIncluded = isIncluded
        }

        var taskTitle: String { request.task.displayDescription }
        var scheduledDate: String { request.scheduledDate ?? "" }
        var scheduledTimeWindow: String { request.scheduledTimeWindow ?? "" }
    }

    let id: UUID
    let createdAt: Date
    var placements: [Placement]

    init(requests: [BatchTaskMutationRequest], createdAt: Date = .now) {
        self.id = UUID()
        self.createdAt = createdAt
        self.placements = requests.map { Placement(request: $0) }
    }

    var selectedRequests: [BatchTaskMutationRequest] {
        placements.filter(\.isIncluded).map(\.request)
    }

    var selectedCount: Int { selectedRequests.count }

    /// Human-readable preflight failures for the editable preview. This is not
    /// the final concurrency check: applyBatch still validates fresh line hashes
    /// immediately before it writes.
    func validationIssues(
        existingSchedule: [String: [ScheduleBlock]],
        availability: AvailabilityModel
    ) -> [String: String] {
        var schedule = existingSchedule
        var issues: [String: String] = [:]
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        for placement in placements where placement.isIncluded {
            guard let date = formatter.date(from: placement.scheduledDate) else {
                issues[placement.id] = "Choose a valid date"
                continue
            }
            let weekday = calendar.component(.weekday, from: date)
            guard availability.activeWeekdayIndexes.contains(weekday) else {
                issues[placement.id] = "Outside your active working days"
                continue
            }
            guard let interval = placement.request.scheduledTimeBlock else {
                issues[placement.id] = "Choose a valid time range"
                continue
            }
            let start = interval.startHour * 60 + interval.startMinute
            let end = interval.endHour * 60 + interval.endMinute
            let free = availability.freeTimeWindows(existingBlocks: schedule[placement.scheduledDate] ?? [])
            guard free.contains(where: { start >= $0.start && end <= $0.end }) else {
                issues[placement.id] = "Conflicts with busy or protected time"
                continue
            }
            schedule[placement.scheduledDate, default: []].append(
                ScheduleBlock(
                    id: "proposal-\(placement.id)",
                    title: placement.taskTitle,
                    interval: interval,
                    palette: .slate,
                    isCompleted: false,
                    isGhost: true
                )
            )
        }
        return issues
    }

    mutating func setIncluded(_ isIncluded: Bool, for placementID: String) {
        guard let index = placements.firstIndex(where: { $0.id == placementID }) else { return }
        placements[index].isIncluded = isIncluded
    }

    mutating func updatePlacement(
        id: String,
        scheduledDate: String,
        scheduledTimeWindow: String
    ) {
        let interval = TimeIntervalBlock(rawValue: scheduledTimeWindow)
        guard let index = placements.firstIndex(where: { $0.id == id }),
              interval.rawValue == scheduledTimeWindow.normalizedWhitespace() else {
            return
        }

        let task = placements[index].request.task
        let parser = MarkdownTaskParser()
        var updatedLine = task.rawLine.normalizedTaskLine
        updatedLine = parser.upsertingToken(named: "status", value: "scheduled", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "date", value: scheduledDate, in: updatedLine)
        updatedLine = parser.upsertingToken(named: "time", value: interval.rawValue, in: updatedLine)

        placements[index].request = BatchTaskMutationRequest(
            task: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: interval.rawValue,
            scheduledTimeBlock: interval,
            rolledCount: nil,
            isRolled: false
        )
    }
}
