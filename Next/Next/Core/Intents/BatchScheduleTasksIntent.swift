import AppIntents

struct BatchScheduleTasksIntent: AppIntent {
    static var title: LocalizedStringResource = "Plan My Week"
    static var description = IntentDescription("Automatically schedules unassigned tasks across the upcoming week based on priority, estimates, and availability.")
    /// Week planning is approval-gated. Opening the app lets the user inspect and
    /// edit the generated plan before the journaled batch write is attempted.
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            NotificationCenter.default.post(name: .nextBatchScheduleRequested, object: nil)
        }
        return .result(dialog: "Opening your week plan in Next. Nothing has been scheduled yet.")
    }
}

extension Notification.Name {
    static let nextBatchScheduleRequested = Notification.Name("next.batchScheduleRequested")
}
