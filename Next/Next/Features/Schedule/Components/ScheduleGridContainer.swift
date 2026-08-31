import SwiftUI

/// Positions one scheduled event within a day column whose overlapping events share its width.
///
/// Keeping this layout state in a stable wrapper lets SwiftUI retarget the same spring when an
/// overlap count changes during a drag, preserving the in-flight velocity instead of jumping frames.
struct ScheduleGridContainer<Content: View>: View {
    private struct EventFrame: Equatable {
        let width: CGFloat
        let horizontalOffset: CGFloat
        let verticalOffset: CGFloat
    }

    let overlapCount: Int
    let overlapIndex: Int
    let verticalOffset: CGFloat
    private let content: (CGFloat) -> Content

    init(
        overlapCount: Int,
        overlapIndex: Int,
        verticalOffset: CGFloat,
        @ViewBuilder content: @escaping (CGFloat) -> Content
    ) {
        self.overlapCount = overlapCount
        self.overlapIndex = overlapIndex
        self.verticalOffset = verticalOffset
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            let resolvedOverlapCount = max(overlapCount, 1)
            // Wi = GridWidth / N, where N is the number of events sharing this time range.
            let rawWidth = geometry.size.width / CGFloat(resolvedOverlapCount)
            let eventWidth = rawWidth.isFinite ? max(rawWidth, 10) : 10
            let eventOffset = eventWidth * CGFloat(min(max(overlapIndex, 0), resolvedOverlapCount - 1))
            let frame = EventFrame(
                width: eventWidth,
                horizontalOffset: eventOffset,
                verticalOffset: verticalOffset
            )

            content(eventWidth)
                .frame(width: eventWidth, alignment: .topLeading)
                .offset(x: eventOffset, y: verticalOffset)
                // A single implicit spring retargets from the presentation value on interruption,
                // retaining velocity as overlapping events expand or contract during a gesture.
                .animation(.spring(response: 0.35, dampingFraction: 0.80), value: frame)
        }
        .allowsHitTesting(true)
    }
}
