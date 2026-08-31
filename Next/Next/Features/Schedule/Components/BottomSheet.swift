import SwiftUI

struct BottomSheet<Content: View>: View {
    let title: String
    @Binding var detent: BottomSheetDetent
    let availableHeight: CGFloat
    let onClose: () -> Void
    let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDrawerHandleLifted = false

    init(
        title: String = "Unscheduled",
        detent: Binding<BottomSheetDetent>,
        availableHeight: CGFloat,
        onClose: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self._detent = detent
        self.availableHeight = availableHeight
        self.onClose = onClose
        self.content = content
    }

    private var activeHeight: CGFloat {
        BottomSheetDetent.clampedHeight(
            detent.height(for: availableHeight),
            availableHeight: availableHeight
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(PaperTheme.emphasisLine)
                .frame(width: 32, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 2)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.2, maximumDistance: TimelineGestureArbitrator.activationDistance)
                        .updating($isDrawerHandleLifted) { _, state, _ in state = true }
                        .onEnded { _ in HapticFeedbackEngine.shared.drawerLift() }
                )
            HStack(alignment: .center) {
                Text(title)
                    .font(.literarySerif(20, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer()

                PaperIconButton(
                    systemName: "xmark",
                    fill: .surfaceEditor,
                    symbolColor: .inkPrimary,
                    accessibilityLabel: "Close \(title)"
                ) {
                    onClose()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .defensiveFrame(height: activeHeight, fallbackHeight: 44)
        .paperSurface()
        .offset(y: isDrawerHandleLifted ? -4 : 0)
        .animation(PaperMotion.animation(PaperMotion.drawerLift, reduceMotion: reduceMotion), value: detent)
        .animation(PaperMotion.animation(PaperMotion.drawerLift, reduceMotion: reduceMotion), value: isDrawerHandleLifted)
    }
}
