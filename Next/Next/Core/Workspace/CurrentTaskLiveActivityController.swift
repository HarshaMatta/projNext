import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Keeps the single, local "current task" Live Activity aligned with the
/// markdown-backed schedule. The controller never writes to the vault.
@MainActor
final class CurrentTaskLiveActivityController {
    func synchronize(tasks: [TaskItem], now: Date = .now) {
        #if canImport(ActivityKit) && os(iOS)
        let candidate = Self.currentTask(in: tasks, now: now)
        Task { await synchronizeActivity(with: candidate, now: now) }
        #endif
    }

    #if canImport(ActivityKit) && os(iOS)
    private var activity: Activity<NextActivityAttributes>?

    private func synchronizeActivity(with task: (TaskItem, Date)?, now: Date) async {
        guard let candidate = task else {
            if let activity {
                await activity.end(nil, dismissalPolicy: .immediate)
                self.activity = nil
            }
            return
        }
        let (task, endDate) = candidate

        let remaining = max(0, Int(ceil(endDate.timeIntervalSince(now) / 60.0)))
        let state = NextActivityAttributes.ContentState(
            taskTitle: task.displayDescription,
            projectTitle: task.projectTitle,
            remainingMinutes: remaining,
            endDate: endDate
        )

        if let activity {
            await activity.update(ActivityContent(state: state, staleDate: endDate))
            return
        }

        let attributes = NextActivityAttributes(taskStableID: task.stableID ?? task.id)
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: endDate),
                pushType: nil
            )
        } catch {
            // Live Activities are best-effort system UI. Schedule data remains
            // canonical in markdown even if the OS rejects a request.
        }
    }
    #endif

    private static func currentTask(in tasks: [TaskItem], now: Date) -> (TaskItem, Date)? {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar.current
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = .current
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        let today = {
            let day = DateFormatter()
            day.calendar = Calendar.current
            day.locale = Locale(identifier: "en_US_POSIX")
            day.timeZone = .current
            day.dateFormat = "yyyy-MM-dd"
            return day.string(from: now)
        }()

        return tasks.compactMap { task -> (TaskItem, Date)? in
            guard !task.isCompletedCheckbox,
                  task.effectiveStatus != .completed,
                  task.scheduledDate == today,
                  let interval = task.scheduledTimeBlock
            else { return nil }
            let start = String(format: "%02d:%02d", interval.startHour, interval.startMinute)
            let end = String(format: "%02d:%02d", interval.endHour, interval.endMinute)
            guard let startDate = dateFormatter.date(from: "\(today) \(start)"),
                  let endDate = dateFormatter.date(from: "\(today) \(end)"),
                  now >= startDate, now < endDate
            else { return nil }
            return (task, endDate)
        }
        .sorted { $0.1 < $1.1 }
        .first
    }
}
