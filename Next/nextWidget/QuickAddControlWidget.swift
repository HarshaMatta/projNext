import WidgetKit
import SwiftUI
import AppIntents

/// Experimental / In-App Preview: Control Widget quick-add button.
/// Excluded from production NextWidgetBundle; direct control-center interaction is not yet advertised as complete.
@available(iOS 18.0, macOS 15.0, *)
struct QuickAddControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.matta.Next.QuickAddControl") {
            ControlWidgetButton(action: QuickAddTaskIntent()) {
                Label("Quick Add Task", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Quick Add Task")
        .description("Opens Next to quickly capture a new task.")
    }
}
