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
            intent: SetTaskCompletionIntent(),
            phrases: [
                "Set \(\.$task) completion in \(.applicationName)",
                "Complete \(\.$task) in \(.applicationName)"
            ],
            shortTitle: "Set Completion",
            systemImageName: "checkmark.circle.fill"
        )
        AppShortcut(
            intent: ToggleTaskIntent(),
            phrases: [
                "Toggle \(\.$task) in \(.applicationName)",
                "Mark \(\.$task) done in \(.applicationName)"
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
                "Preview week plan in \(.applicationName)"
            ],
            shortTitle: "Plan My Week (Preview)",
            systemImageName: "calendar.badge.clock"
        )
    }
}
