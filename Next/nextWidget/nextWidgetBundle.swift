import WidgetKit
import SwiftUI

@main
struct nextWidgetBundle: WidgetBundle {
    var body: some Widget {
        nextWidget()
        if #available(iOS 18.0, macOS 15.0, *) {
            TaskCompletionControlWidget()
            QuickAddControlWidget()
        }
        #if canImport(ActivityKit) && os(iOS)
        NextLiveActivity()
        #endif
    }
}
