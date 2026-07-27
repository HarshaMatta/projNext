import AppIntents

struct NextAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateTaskIntent(),
            phrases: [
                "Add a task to \(.applicationName)",
                "Create a task in \(.applicationName)"
            ],
            shortTitle: "Add Task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: ToggleTaskIntent(),
            phrases: [
                "Mark \(\.$task) done in \(.applicationName)",
                "Toggle \(\.$task) in \(.applicationName)"
            ],
            shortTitle: "Toggle Task",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: GetTasksForTodayIntent(),
            phrases: [
                "What's on my \(.applicationName) schedule today",
                "Show my \(.applicationName) schedule"
            ],
            shortTitle: "Today's Schedule",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: BatchScheduleTasksIntent(),
            phrases: [
                "Plan my week in \(.applicationName)",
                "Batch schedule in \(.applicationName)"
            ],
            shortTitle: "Plan My Week",
            systemImageName: "calendar.badge.clock"
        )
    }
}
