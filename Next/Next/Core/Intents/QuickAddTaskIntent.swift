import AppIntents
import Foundation

struct QuickAddTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Quick Add Task"
    static var description = IntentDescription("Opens Next to quickly capture a new task.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        WorkspaceIntentMailbox.shared.offer(.capture)
        NotificationCenter.default.post(name: .quickAddTaskTriggered, object: nil)
        return .result()
    }
}

extension Notification.Name {
    static let quickAddTaskTriggered = Notification.Name("Next.quickAddTaskTriggered")
}
