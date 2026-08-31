import SwiftUI

/// PreferenceKey to report frame bounds anchors for onboarding spotlight targets.
public struct SpotlightAnchorKey: PreferenceKey {
    public typealias Value = [OnboardingStep: Anchor<CGRect>]
    public static var defaultValue: Value = [:]
    public static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

public extension View {
    /// Tags a SwiftUI view as a target for a specific onboarding walkthrough step.
    func spotlightTarget(_ step: OnboardingStep) -> some View {
        self.anchorPreference(key: SpotlightAnchorKey.self, value: .bounds) { anchor in
            [step: anchor]
        }
    }
}

/// Inverted cutout shape for the spotlight overlay covering the window.
private struct InvertedCutoutShape: Shape {
    let targetRect: CGRect?
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        if let targetRect {
            let insetRect = targetRect.insetBy(dx: -6, dy: -6)
            path.addRoundedRect(in: insetRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        }
        return path
    }
}

/// Floating macOS Spotlight overlay component with inverted cutout and adaptive popover card.
struct MacSpotlightTourOverlay: View {
    @ObservedObject var onboardingManager: OnboardingManager
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPulsing = false

    var body: some View {
        guard let activeStep = onboardingManager.currentStep else {
            return AnyView(EmptyView())
        }

        return AnyView(
            GeometryReader { geometry in
                overlayContent(for: activeStep, in: geometry)
            }
            .ignoresSafeArea()
            .onAppear {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    isPulsing = true
                }
            }
        )
    }

    @ViewBuilder
    private func overlayContent(for activeStep: OnboardingStep, in geometry: GeometryProxy) -> some View {
        SpotlightOverlayContainer(
            activeStep: activeStep,
            geometry: geometry,
            onboardingManager: onboardingManager,
            isPulsing: isPulsing
        )
    }
}

private struct SpotlightOverlayContainer: View {
    let activeStep: OnboardingStep
    let geometry: GeometryProxy
    @ObservedObject var onboardingManager: OnboardingManager
    let isPulsing: Bool

    var body: some View {
        GeometryReader { _ in
            Color.clear
                .overlayPreferenceValue(SpotlightAnchorKey.self) { anchors in
                    let targetAnchor = anchors[activeStep]
                    let targetRect = targetAnchor != nil ? geometry[targetAnchor!] : nil
                    let windowSize = geometry.size

                    ZStack {
                        // Inverted cutout backdrop
                        InvertedCutoutShape(targetRect: targetRect, cornerRadius: 10)
                            .fill(style: FillStyle(eoFill: true))
                            .foregroundStyle(Color.black.opacity(0.58))
                            .onTapGesture {
                                // Prevent dismissing when clicking dark mask
                            }

                        // Pulsing spotlight ring around target
                        if let targetRect {
                            let insetRect = targetRect.insetBy(dx: -6, dy: -6)
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.selectionAccent, lineWidth: 2)
                                .shadow(color: Color.selectionAccent.opacity(isPulsing ? 0.7 : 0.2), radius: isPulsing ? 8 : 2)
                                .frame(width: insetRect.width, height: insetRect.height)
                                .position(x: insetRect.midX, y: insetRect.midY)
                                .allowsHitTesting(false)
                        }

                        // Floating Card Card
                        tooltipCard(activeStep: activeStep, targetRect: targetRect, windowSize: windowSize)
                    }
                    .frame(width: windowSize.width, height: windowSize.height)
                }
        }
    }

    @ViewBuilder
    private func tooltipCard(
        activeStep: OnboardingStep,
        targetRect: CGRect?,
        windowSize: CGSize
    ) -> some View {
        let cardWidth: CGFloat = 400
        let cardPos = calculateCardPosition(targetRect: targetRect, windowSize: windowSize, cardWidth: cardWidth)

        VStack(alignment: .leading, spacing: 14) {
            // Header: Phase badge & Progress
            HStack(spacing: 8) {
                Text(activeStep.phase.rawValue)
                    .font(.organicMono(10, weight: .bold))
                    .foregroundStyle(Color.selectionAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.surfaceAccentSelected)
                    .clipShape(Capsule())

                Spacer()

                Text("Step \(onboardingManager.currentStepIndex + 1) of \(onboardingManager.totalStepsCount)")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
            }

            // Title & Description
            VStack(alignment: .leading, spacing: 6) {
                Text(activeStep.title)
                    .font(.literarySerif(18, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text(activeStep.message)
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Exercise Prompt Badge if applicable
            if let hint = activeStep.exerciseHint {
                HStack(spacing: 6) {
                    Image(systemName: "hand.tap")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.selectionAccent)

                    Text(hint)
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
            }

            // Buttons & Keyboard navigation hints
            HStack(spacing: 10) {
                Button("Skip", action: onboardingManager.skip)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                if onboardingManager.currentStepIndex > 0 {
                    Button("Back", action: onboardingManager.previous)
                        .font(.editorialSans(13, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                        .buttonStyle(.plain)
                }

                Button(action: onboardingManager.advance) {
                    HStack(spacing: 4) {
                        Text(onboardingManager.currentStepIndex == onboardingManager.totalStepsCount - 1 ? "Finish" : "Next")
                        Image(systemName: "arrow.right")
                    }
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .paperSurface(fill: Color.surfaceSuccess, stroke: PaperTheme.emphasisLine)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: cardWidth)
        .paperCardStyle()
        .shadow(color: Color.black.opacity(0.25), radius: 16, x: 0, y: 8)
        .position(cardPos)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: cardPos)
    }

    private func calculateCardPosition(
        targetRect: CGRect?,
        windowSize: CGSize,
        cardWidth: CGFloat
    ) -> CGPoint {
        let cardHeight: CGFloat = 220
        let margin: CGFloat = 16

        guard let rect = targetRect else {
            // Default center-bottom positioning if target element not visible
            return CGPoint(x: windowSize.width / 2, y: max(windowSize.height - cardHeight / 2 - 40, cardHeight / 2 + 20))
        }

        var posX: CGFloat = rect.midX
        var posY: CGFloat = rect.maxY + cardHeight / 2 + margin

        // If card exceeds bottom window boundary, place above target
        if posY + cardHeight / 2 > windowSize.height - margin {
            posY = rect.minY - cardHeight / 2 - margin
        }

        // Clamp positions to window edges
        posX = max(cardWidth / 2 + margin, min(posX, windowSize.width - cardWidth / 2 - margin))
        posY = max(cardHeight / 2 + margin, min(posY, windowSize.height - cardHeight / 2 - margin))

        return CGPoint(x: posX, y: posY)
    }
}
