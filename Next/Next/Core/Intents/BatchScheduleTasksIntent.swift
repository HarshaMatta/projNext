import AppIntents
import Foundation

struct BatchScheduleTasksIntent: AppIntent {
    static var title: LocalizedStringResource = "Plan My Week (In-App Preview)"
    static var description = IntentDescription("Opens Next to review week planning. Direct background scheduling is not yet supported.")
    /// Week planning is approval-gated and requires in-app user confirmation.
    /// Direct automated headless scheduling is not advertised as complete.
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            WorkspaceIntentMailbox.shared.offer(.weekPlanning)
            NotificationCenter.default.post(name: .nextBatchScheduleRequested, object: nil)
        }
        return .result(dialog: "Opening your week plan in Next. Nothing has been scheduled yet. Automated background scheduling is not yet supported.")
    }
}

extension Notification.Name {
    static let nextBatchScheduleRequested = Notification.Name("next.batchScheduleRequested")
}
