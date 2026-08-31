import Foundation

nonisolated enum SchedulingConstraintSolver {
    /// Generates batch scheduling mutation proposals fitting unassigned staging tasks
    /// into open free time windows across target week dates.
    static func proposeWeekPlan(
        stagingTasks: [TaskItem],
        targetDates: [String],
        existingSchedule: [String: [ScheduleBlock]],
        availability: AvailabilityModel = .default,
        projectTitle: String? = nil,
        maximumTasks: Int? = nil
    ) -> [BatchTaskMutationRequest] {
        // Filter eligible staging tasks
        let eligibleTasks = stagingTasks.filter { task in
            !task.isCompletedCheckbox &&
            task.effectiveStatus != .completed &&
            task.scheduledTimeWindow == nil &&
            projectTitle.map {
                task.projectTitle.normalizedWhitespace().caseInsensitiveCompare($0.normalizedWhitespace()) == .orderedSame
            } ?? true
        }

        let sortedTasks = prioritizedTasks(eligibleTasks)
        let proposalLimit = maximumTasks.map { max(0, $0) }
        guard proposalLimit != 0 else { return [] }

        var proposals: [BatchTaskMutationRequest] = []
        var mutableSchedule = existingSchedule

        for task in sortedTasks {
            if let proposalLimit, proposals.count >= proposalLimit { break }
            let durationMinutes: Int
            if let estimateSeconds = task.estimate, estimateSeconds.isFinite, estimateSeconds > 0 {
                durationMinutes = max(15, Int(estimateSeconds / 60))
            } else {
                durationMinutes = 30 // 30m default estimate
            }

            // Find first day with a free window that fits the duration
            var scheduled = false
            for date in targetDates {
                guard !scheduled else { break }
                guard isActiveDate(date, availability: availability) else { continue }

                let currentBlocks = mutableSchedule[date] ?? []
                let freeWindows = availability.freeTimeWindows(existingBlocks: currentBlocks)

                for window in freeWindows {
                    let windowCapacity = window.end - window.start
                    if windowCapacity >= durationMinutes {
                        let slotStart = window.start
                        let slotEnd = slotStart + durationMinutes

                        let timeBlock = TimeIntervalBlock(
                            startHour: slotStart / 60,
                            startMinute: slotStart % 60,
                            endHour: slotEnd / 60,
                            endMinute: slotEnd % 60
                        )

                        let parser = MarkdownTaskParser()
                        let timeWindowStr = timeBlock.rawValue
                        var updatedLine = task.rawLine.normalizedTaskLine
                        updatedLine = parser.upsertingToken(named: "status", value: "scheduled", in: updatedLine)
                        updatedLine = parser.upsertingToken(named: "date", value: date, in: updatedLine)
                        updatedLine = parser.upsertingToken(named: "time", value: timeWindowStr, in: updatedLine)

                        let request = BatchTaskMutationRequest(
                            task: task,
                            updatedLine: updatedLine,
                            isCompletedCheckbox: false,
                            explicitStatus: .scheduled,
                            effectiveStatus: .scheduled,
                            scheduledDate: date,
                            scheduledTimeWindow: timeWindowStr,
                            scheduledTimeBlock: timeBlock,
                            rolledCount: nil,
                            isRolled: false
                        )

                        proposals.append(request)

                        // Update mutable schedule for subsequent task fittings
                        let newBlock = ScheduleBlock(
                            id: task.id,
                            title: task.displayDescription,
                            interval: timeBlock,
                            palette: .none,
                            isCompleted: false,
                            isGhost: false
                        )
                        mutableSchedule[date, default: []].append(newBlock)
                        scheduled = true
                        break
                    }
                }
            }
        }

        return proposals
    }

    static func prioritizedTasks(_ tasks: [TaskItem]) -> [TaskItem] {
        // Priority P1 > P2 > P3 > P4 > none, then larger estimates first ("big rocks" principle).
        tasks.sorted { lhs, rhs in
            let lhsDeadline = lhs.deadline ?? "9999-12-31"
            let rhsDeadline = rhs.deadline ?? "9999-12-31"
            if lhsDeadline != rhsDeadline { return lhsDeadline < rhsDeadline }
            let lhsPriority = lhs.priority?.rank ?? Int.max
            let rhsPriority = rhs.priority?.rank ?? Int.max
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }

            let lhsEstimate = lhs.estimate ?? 0
            let rhsEstimate = rhs.estimate ?? 0
            if lhsEstimate != rhsEstimate {
                return lhsEstimate > rhsEstimate
            }

            return lhs.displayDescription < rhs.displayDescription
        }
    }

    private static func isActiveDate(_ value: String, availability: AvailabilityModel) -> Bool {
        let components = value.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: availability.defaultTimeZoneIdentifier) ?? .current
        guard let date = calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: components[0],
            month: components[1],
            day: components[2],
            hour: 12
        )) else {
            return false
        }
        return availability.activeWeekdayIndexes.contains(calendar.component(.weekday, from: date))
    }
}
