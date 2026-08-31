import SwiftUI

extension CGFloat {
    func finiteNonNegative(fallback: CGFloat) -> CGFloat {
        isFinite && !isNaN ? Swift.max(0, self) : fallback
    }
}

extension View {
    /// Prevents transient GeometryReader zero/invalid values from reaching frame modifiers.
    func defensiveFrame(
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        minWidth: CGFloat? = nil,
        minHeight: CGFloat? = nil,
        fallbackWidth: CGFloat = 44,
        fallbackHeight: CGFloat = 44
    ) -> some View {
        frame(
            minWidth: minWidth?.finiteNonNegative(fallback: fallbackWidth),
            idealWidth: width?.finiteNonNegative(fallback: fallbackWidth),
            maxWidth: width?.finiteNonNegative(fallback: fallbackWidth),
            minHeight: minHeight?.finiteNonNegative(fallback: fallbackHeight),
            idealHeight: height?.finiteNonNegative(fallback: fallbackHeight),
            maxHeight: height?.finiteNonNegative(fallback: fallbackHeight)
        )
    }

    func minimumTouchTarget(_ size: CGFloat = 44) -> some View {
        frame(minWidth: size, minHeight: size).contentShape(Rectangle())
    }

    func singleLineBadge() -> some View {
        lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}
