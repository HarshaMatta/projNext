import WidgetKit
import SwiftUI
import AppIntents

/// Experimental / In-App Preview: Control Widget toggle integration.
/// Excluded from production NextWidgetBundle; direct control-center interaction is not yet advertised as complete.
@available(iOS 18.0, macOS 15.0, *)
struct TaskCompletionControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.matta.Next.TaskCompletionControl") {
            ControlWidgetToggle(
                "Toggle Task",
                isOn: false,
                action: ToggleTaskIntent()
            ) { isCompleted in
                Label(isCompleted ? "Task Completed" : "Complete Task", systemImage: isCompleted ? "checkmark.circle.fill" : "circle")
            }
        }
        .displayName("Complete Task")
        .description("Toggles task completion status for the top active task.")
    }
}
