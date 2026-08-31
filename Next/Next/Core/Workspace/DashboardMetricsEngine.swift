import Foundation
import Combine

nonisolated struct DeadlineTaskItem: Identifiable, Hashable, Sendable {
    enum Urgency: String, Sendable {
        case overdue
        case dueThisWeek
        case upcoming
    }

    var id: String { task.id }
    let task: TaskItem
    let deadlineDateString: String
    let daysRemaining: Int
    let urgency: Urgency
}

nonisolated struct ProjectTimeDistribution: Identifiable, Hashable, Sendable {
    var id: String { projectTitle }
    let projectTitle: String
    let palette: ProjectPalette
    let focusMinutes: Int
    let taskCount: Int
}

nonisolated struct VaultHealthSummary: Sendable {
    let totalWarnings: Int
    let warningsByType: [TaskFormatWarning: Int]
    let taskCountWithWarnings: Int
}

nonisolated struct DashboardMetricsSnapshot: Sendable {
    let completedTodayCount: Int
    let totalTodayCount: Int
    let todayVelocity: Double
    let completedThisWeekCount: Int
    let totalThisWeekCount: Int
    let weeklyVelocity: Double
    
    let plannedFocusMinutesToday: Int
    let completedFocusMinutesToday: Int
    let maxWorkingMinutesToday: Int
    let capacityFillPercentage: Double
    
    let nextUpTask: TaskItem?
    let deadlineTasks: [DeadlineTaskItem]
    let highFrictionTasks: [TaskItem]
    let vaultHealth: VaultHealthSummary
    let projectDistributions: [ProjectTimeDistribution]
    
    let dailyTokenUsage: Int
    let dailyTokenLimit: Int
    let tokenUsagePercentage: Double
}

@MainActor
final class DashboardMetricsEngine: ObservableObject {
    private static let isoDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func computeSnapshot(
        from tasks: [TaskItem],
        availability: AvailabilityModel,
        now: Date = Date(),
        aiDailyUsage: Int = TokenBudgetTracker.shared.dailyUsage,
        aiDailyLimit: Int = 100_000
    ) -> DashboardMetricsSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let todayString = isoDateFormatter.string(from: now)
        let startOfToday = calendar.startOfDay(for: now)
        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) else {
            return emptySnapshot()
        }
        
        guard let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: startOfToday) else {
            return emptySnapshot()
        }

        // Today & Velocity
        let todayTasks = tasks.filter { $0.scheduledDate == todayString }
        let completedToday = todayTasks.filter(\.isCompleted).count
        let totalToday = todayTasks.count
        let todayVelocity = totalToday > 0 ? Double(completedToday) / Double(totalToday) : 0.0
        
        let weekTasks = tasks.filter { task in
            let isScheduledThisWeek: Bool
            if let scheduledDate = task.scheduledDate,
               let date = isoDateFormatter.date(from: scheduledDate) {
                isScheduledThisWeek = date >= sevenDaysAgo && date < startOfTomorrow
            } else {
                isScheduledThisWeek = false
            }
            let wasCompletedThisWeek: Bool
            if let completedAt = task.completedAt {
                wasCompletedThisWeek = completedAt >= sevenDaysAgo && completedAt < startOfTomorrow
            } else {
                wasCompletedThisWeek = false
            }
            return isScheduledThisWeek || wasCompletedThisWeek
        }
        let completedThisWeek = weekTasks.filter { task in
            guard task.isCompleted else { return false }
            return true
        }.count
        let totalThisWeek = weekTasks.count
        let weeklyVelocity = totalThisWeek > 0 ? Double(completedThisWeek) / Double(totalThisWeek) : 0

        // Focus & Capacity
        var plannedMinutes = 0
        var completedMinutes = 0
        for task in todayTasks {
            let taskMinutes: Int
            if let estimate = task.estimate {
                taskMinutes = Int(estimate / 60)
            } else if let block = task.scheduledTimeBlock {
                taskMinutes = block.durationInMinutes
            } else {
                taskMinutes = 30 // default estimate fallback
            }
            
            plannedMinutes += taskMinutes
            if let spent = task.spent {
                completedMinutes += Int(spent / 60)
            } else if task.isCompleted {
                // Preserve a useful value for older completed tasks that predate
                // the spent token, while never treating an incomplete task's plan
                // as time actually executed.
                completedMinutes += taskMinutes
            }
        }
        
        let maxWorkingMinutes = availability.maxWorkingHoursPerDay * 60
        let capacityFill = maxWorkingMinutes > 0 ? Double(plannedMinutes) / Double(maxWorkingMinutes) : 0.0

        // Next Up Task: Highest priority unscheduled or active today task
        let activeUncompleted = tasks.filter { !$0.isCompleted && $0.effectiveStatus != .completed }
        let nextUp = activeUncompleted.sorted { lhs, rhs in
            let lhsPriority = lhs.priority?.rank ?? 99
            let rhsPriority = rhs.priority?.rank ?? 99
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
            if (lhs.scheduledDate == todayString) != (rhs.scheduledDate == todayString) {
                return lhs.scheduledDate == todayString
            }
            if lhs.scheduledDate != rhs.scheduledDate {
                return (lhs.scheduledDate ?? "9999-12-31") < (rhs.scheduledDate ?? "9999-12-31")
            }
            if lhs.sourceFileURL != rhs.sourceFileURL {
                return lhs.sourceFileURL.path < rhs.sourceFileURL.path
            }
            return lhs.sourceLineNumber < rhs.sourceLineNumber
        }.first

        // Deadline Radar
        let deadlineTasks: [DeadlineTaskItem] = activeUncompleted.compactMap { task in
            guard let deadlineStr = task.deadline,
                  let deadlineDate = isoDateFormatter.date(from: deadlineStr) else { return nil }
            let days = calendar.dateComponents([.day], from: startOfToday, to: calendar.startOfDay(for: deadlineDate)).day ?? 0
            let urgency: DeadlineTaskItem.Urgency
            if days < 0 {
                urgency = .overdue
            } else if days <= 7 {
                urgency = .dueThisWeek
            } else {
                urgency = .upcoming
            }
            return DeadlineTaskItem(
                task: task,
                deadlineDateString: deadlineStr,
                daysRemaining: days,
                urgency: urgency
            )
        }.sorted {
            $0.daysRemaining == $1.daysRemaining
                ? $0.task.id < $1.task.id
                : $0.daysRemaining < $1.daysRemaining
        }

        // Friction / Rolled Tasks
        let highFriction = activeUncompleted.filter { task in
            guard let rolled = task.rolledCount else { return false }
            return rolled >= 2
        }.sorted {
            let lhsCount = $0.rolledCount ?? 0
            let rhsCount = $1.rolledCount ?? 0
            return lhsCount == rhsCount ? $0.id < $1.id : lhsCount > rhsCount
        }

        // Vault Health
        var warningCounts: [TaskFormatWarning: Int] = [:]
        var tasksWithWarningsCount = 0
        for task in tasks {
            if !task.warnings.isEmpty {
                tasksWithWarningsCount += 1
                for warning in task.warnings {
                    warningCounts[warning, default: 0] += 1
                }
            }
        }
        let totalWarnings = warningCounts.values.reduce(0, +)
        let vaultHealth = VaultHealthSummary(
            totalWarnings: totalWarnings,
            warningsByType: warningCounts,
            taskCountWithWarnings: tasksWithWarningsCount
        )

        // Project Time Distribution
        let groupedByProject = Dictionary(grouping: activeUncompleted, by: \.projectTitle)
        var projectDistributions: [ProjectTimeDistribution] = []
        projectDistributions.reserveCapacity(groupedByProject.count)
        for (title, projectTasks) in groupedByProject {
            var minutes = 0
            for task in projectTasks {
                if let estimate = task.estimate {
                    minutes += Int(estimate / 60)
                } else if let block = task.scheduledTimeBlock {
                    minutes += block.durationInMinutes
                } else {
                    minutes += 30
                }
            }
            let palette = ProjectAccentCatalog.shared.palette(for: title)
            projectDistributions.append(ProjectTimeDistribution(
                projectTitle: title,
                palette: palette,
                focusMinutes: minutes,
                taskCount: projectTasks.count
            ))
        }
        projectDistributions.sort {
            $0.focusMinutes == $1.focusMinutes
                ? $0.projectTitle.localizedCaseInsensitiveCompare($1.projectTitle) == .orderedAscending
                : $0.focusMinutes > $1.focusMinutes
        }

        // AI Token Usage
        let tokenPercentage = aiDailyLimit > 0 ? Double(aiDailyUsage) / Double(aiDailyLimit) : 0.0

        return DashboardMetricsSnapshot(
            completedTodayCount: completedToday,
            totalTodayCount: totalToday,
            todayVelocity: todayVelocity,
            completedThisWeekCount: completedThisWeek,
            totalThisWeekCount: totalThisWeek,
            weeklyVelocity: weeklyVelocity,
            plannedFocusMinutesToday: plannedMinutes,
            completedFocusMinutesToday: completedMinutes,
            maxWorkingMinutesToday: maxWorkingMinutes,
            capacityFillPercentage: capacityFill,
            nextUpTask: nextUp,
            deadlineTasks: deadlineTasks,
            highFrictionTasks: highFriction,
            vaultHealth: vaultHealth,
            projectDistributions: projectDistributions,
            dailyTokenUsage: aiDailyUsage,
            dailyTokenLimit: aiDailyLimit,
            tokenUsagePercentage: tokenPercentage
        )
    }

    private static func emptySnapshot() -> DashboardMetricsSnapshot {
        DashboardMetricsSnapshot(
            completedTodayCount: 0,
            totalTodayCount: 0,
            todayVelocity: 0,
            completedThisWeekCount: 0,
            totalThisWeekCount: 0,
            weeklyVelocity: 0,
            plannedFocusMinutesToday: 0,
            completedFocusMinutesToday: 0,
            maxWorkingMinutesToday: 480,
            capacityFillPercentage: 0,
            nextUpTask: nil,
            deadlineTasks: [],
            highFrictionTasks: [],
            vaultHealth: VaultHealthSummary(totalWarnings: 0, warningsByType: [:] , taskCountWithWarnings: 0),
            projectDistributions: [],
            dailyTokenUsage: 0,
            dailyTokenLimit: 100_000,
            tokenUsagePercentage: 0
        )
    }
}
