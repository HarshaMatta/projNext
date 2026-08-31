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
        var issues: [String: String] = [:]
        let selected = placements.filter(\.isIncluded)
        for placement in selected where placement.request.scheduledTimeBlock == nil {
            issues[placement.id] = "Choose a valid time range"
        }
        let schedulingPlacements = selected.compactMap { placement -> SchedulingPlacement? in
            guard let interval = placement.request.scheduledTimeBlock else { return nil }
            return SchedulingPlacement(
                id: placement.id,
                title: placement.taskTitle,
                date: placement.scheduledDate,
                interval: interval
            )
        }
        for issue in SchedulingConflictValidator.validate(
            schedulingPlacements,
            existingSchedule: existingSchedule,
            availability: availability
        ) {
            switch issue.reason {
            case .invalidDate: issues[issue.placement.id] = "Choose a valid date"
            case .inactiveDay: issues[issue.placement.id] = "Outside your active working days"
            case .busyOrProtectedTime: issues[issue.placement.id] = "Conflicts with busy or protected time"
            }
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
