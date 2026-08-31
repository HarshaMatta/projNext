import SwiftUI
import WidgetKit

@main
struct NextWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        UpNextWidget()
        QuickCaptureWidget()
        TodayGlanceWidget()
        #if os(iOS)
        NextEventLockScreen()
        TaskProgressLockScreen()
        #endif
    }
}
