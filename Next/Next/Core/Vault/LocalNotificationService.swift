import Foundation
import UserNotifications

final class LocalNotificationService: @unchecked Sendable {
    static let shared = LocalNotificationService()

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func scheduleNotification(for task: TaskItem) {
        guard !task.isCompletedCheckbox, task.effectiveStatus != .completed else {
            removeNotification(for: task.id)
            return
        }
        guard let dateStr = task.scheduledDate else { return }

        let content = UNMutableNotificationContent()
        content.title = task.displayDescription
        content.body = "Scheduled for today in project '\(task.projectTitle)'"
        content.sound = .default

        let components = dateStr.components(separatedBy: "-")
        guard components.count == 3,
              let year = Int(components[0]),
              let month = Int(components[1]),
              let day = Int(components[2]) else { return }

        var dateComponents = DateComponents()
        dateComponents.year = year
        dateComponents.month = month
        dateComponents.day = day
        dateComponents.hour = 9

        if let timeWindow = task.scheduledTimeWindow {
            let parts = timeWindow.components(separatedBy: "-")
            if let startTime = parts.first {
                let timeParts = startTime.components(separatedBy: ":")
                if timeParts.count == 2, let h = Int(timeParts[0]), let m = Int(timeParts[1]) {
                    dateComponents.hour = h
                    dateComponents.minute = m
                }
            }
        }

        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
        let request = UNNotificationRequest(identifier: task.id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    func removeNotification(for taskID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [taskID])
    }
}
