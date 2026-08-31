import SwiftUI

enum TimelineGestureArbitrator {
    static let activationDistance: CGFloat = 10

    static func isActivated(_ translation: CGSize) -> Bool {
        max(abs(translation.width), abs(translation.height)) >= activationDistance
    }

    static func isVerticalDrag(_ translation: CGSize) -> Bool {
        isActivated(translation) && abs(translation.height) >= abs(translation.width)
    }

    static func snappedMinute(for yOffset: CGFloat) -> Int {
        let slot = ScheduleTimelineLayoutMetrics.fifteenMinPoints
        let snapped = (yOffset / slot).rounded() * slot
        return ScheduleTimelineLayoutMetrics.minute(forYOffset: snapped)
    }

    static func snappedOffset(for yOffset: CGFloat) -> CGFloat {
        let slot = ScheduleTimelineLayoutMetrics.fifteenMinPoints
        return (yOffset / slot).rounded() * slot
    }
}
