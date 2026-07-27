import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Manages NSUserActivity instances for Apple Handoff continuity
/// between macOS and iOS devices.
@MainActor
final class HandoffController: ObservableObject {
    static let viewTaskActivityType = "com.matta.Next.viewTask"
    static let viewScheduleActivityType = "com.matta.Next.viewSchedule"

    @Published private(set) var currentActivity: NSUserActivity?

    func advertiseTaskViewing(taskID: String, taskTitle: String, projectTitle: String) {
        let activity = NSUserActivity(activityType: Self.viewTaskActivityType)
        activity.title = "Viewing: \(taskTitle)"
        activity.userInfo = [
            "taskID": taskID,
            "taskTitle": taskTitle,
            "projectTitle": projectTitle
        ]
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = true
        activity.becomeCurrent()
        currentActivity = activity
    }

    func advertiseScheduleViewing(dateString: String) {
        let activity = NSUserActivity(activityType: Self.viewScheduleActivityType)
        activity.title = "Viewing schedule for \(dateString)"
        activity.userInfo = ["dateString": dateString]
        activity.isEligibleForHandoff = true
        activity.becomeCurrent()
        currentActivity = activity
    }

    func invalidate() {
        currentActivity?.invalidate()
        currentActivity = nil
    }

    func continueActivity(_ activity: NSUserActivity) {
        switch activity.activityType {
        case Self.viewTaskActivityType:
            guard let taskID = activity.userInfo?["taskID"] as? String else { return }
            NotificationCenter.default.post(name: .nextHandoffTaskRequested, object: taskID)
        case Self.viewScheduleActivityType:
            let date = activity.userInfo?["dateString"] as? String
            NotificationCenter.default.post(name: .nextHandoffScheduleRequested, object: date)
        default:
            break
        }
    }
}

extension Notification.Name {
    static let nextHandoffTaskViewed = Notification.Name("next.handoffTaskViewed")
    static let nextHandoffScheduleViewed = Notification.Name("next.handoffScheduleViewed")
    static let nextHandoffTaskRequested = Notification.Name("next.handoffTaskRequested")
    static let nextHandoffScheduleRequested = Notification.Name("next.handoffScheduleRequested")
}
