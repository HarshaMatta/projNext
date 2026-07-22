import SwiftUI

/// A spatially responsive card wrapper for staging-pool interactions.
///
/// The wrapped content receives local lift, tilt, and rubber-banded translation while dragging.
/// A fast downward release is handed to `onMomentumDismiss`; all other releases settle at origin.
struct PhysicsStagingCard<Content: View>: View {
    /// The maximum direct translation before resistance begins on each axis.
    let dragThreshold: CGSize
    let onMomentumDismiss: () -> Void
    private let content: Content

    @State private var activeTranslation: CGSize = .zero
    @State private var activeVelocity: CGSize = .zero
    @State private var isDragging = false

    init(
        dragThreshold: CGSize = CGSize(width: 160, height: 180),
        onMomentumDismiss: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.dragThreshold = dragThreshold
        self.onMomentumDismiss = onMomentumDismiss
        self.content = content()
    }

    var body: some View {
        content
            .scaleEffect(isDragging ? 1.04 : 1.0)
            // Active staging-card lift: response 0.20s, damping 0.70.
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isDragging)
            .rotationEffect(.degrees(velocityTiltAngle))
            .offset(rubberBandedTranslation)
            // Flatten arbitrary staging-card content before the dynamic drag shadow is rendered.
            .compositingGroup()
            .shadow(color: Color.black.opacity(isDragging ? 0.20 : 0.10), radius: shadowRadius, y: isDragging ? 8 : 3)
            .gesture(dragGesture)
            .accessibilityAddTraits(isDragging ? .isSelected : [])
    }

    /// Apple-style rubber-banding for an overscrolling translation within the given dimension.
    static func calculateRubberBand(translation: CGFloat, dimension: CGFloat) -> CGFloat {
        guard dimension > 0 else { return 0 }
        return (1.0 - (1.0 / ((abs(translation) * 0.55 / dimension) + 1.0))) * dimension
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                isDragging = true
                activeTranslation = value.translation
                activeVelocity = CGSize(width: value.velocity.width, height: value.velocity.height)
            }
            .onEnded { value in
                let predictedDownwardVelocity = max(
                    value.velocity.height,
                    predictedVelocity(from: value).height
                )

                if predictedDownwardVelocity > 1_200 {
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                        isDragging = false
                    }
                    onMomentumDismiss()
                } else {
                    // Non-dismissed staging cards return home with a soft stabilizing spring.
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                        activeTranslation = .zero
                        activeVelocity = .zero
                        isDragging = false
                    }
                }
            }
    }

    private var rubberBandedTranslation: CGSize {
        CGSize(
            width: rubberBanded(activeTranslation.width, threshold: dragThreshold.width),
            height: rubberBanded(activeTranslation.height, threshold: dragThreshold.height)
        )
    }

    private var shadowRadius: CGFloat {
        let displacement = hypot(activeTranslation.width, activeTranslation.height)
        return min(24.0, 4.0 + (displacement / 8.0))
    }

    /// θ = clamp(velocityX / 100, -10°, 10°), giving horizontal motion a small air-resistance tilt.
    private var velocityTiltAngle: Double {
        max(-10.0, min(10.0, activeVelocity.width / 100.0))
    }

    private func rubberBanded(_ translation: CGFloat, threshold: CGFloat) -> CGFloat {
        let magnitude = abs(translation)
        guard magnitude > threshold, threshold > 0 else { return translation }

        let overshoot = magnitude - threshold
        let resistedOvershoot = Self.calculateRubberBand(translation: overshoot, dimension: threshold)
        return translation.sign == .minus ? -(threshold + resistedOvershoot) : threshold + resistedOvershoot
    }

    /// `predictedEndTranslation` provides the projected release direction; normalize its delta to
    /// SwiftUI's approximately 0.1-second prediction horizon for an estimated points/second value.
    private func predictedVelocity(from value: DragGesture.Value) -> CGSize {
        CGSize(
            width: (value.predictedEndTranslation.width - value.translation.width) / 0.1,
            height: (value.predictedEndTranslation.height - value.translation.height) / 0.1
        )
    }
}
