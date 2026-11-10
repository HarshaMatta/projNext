import SwiftUI

/// Compatibility adapter; the shared row itself knows only completion state and callbacks.
extension TactileTaskRow {
    init(task: TaskItem, projectColor: Color, checkmarkInk: Color,
         @ViewBuilder title: @escaping () -> Title, @ViewBuilder trailing: @escaping () -> Trailing,
         updateModelCompletion: @escaping () -> Void) {
        self.init(isCompleted: task.isCompleted, projectColor: projectColor, checkmarkInk: checkmarkInk,
                  title: title, trailing: trailing, updateModelCompletion: updateModelCompletion)
    }
}
