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
                "Mark \(\.$task) complete in \(.applicationName)",
                "Set \(\.$task) completion in \(.applicationName)"
            ],
            shortTitle: "Complete Task",
            systemImageName: "checkmark.circle.fill"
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
            intent: GetTaskChangesIntent(),
            phrases: [
                "Get task changes from \(.applicationName)",
                "Check for task updates in \(.applicationName)"
            ],
            shortTitle: "Get Task Changes",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: BatchUpdateTasksIntent(),
            phrases: [
                "Batch update tasks in \(.applicationName)",
                "Sync task batch in \(.applicationName)"
            ],
            shortTitle: "Batch Update",
            systemImageName: "square.stack.3d.up"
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
