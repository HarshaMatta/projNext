import SwiftUI

struct BottomSheet<Content: View>: View {
    let title: String
    @Binding var detent: BottomSheetDetent
    let availableHeight: CGFloat
    let onClose: () -> Void
    let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String = "Staging Pool",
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
            HStack(alignment: .center) {
                Text(title)
                    .font(.literarySerif(24, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "minus")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color(red: 44/255, green: 42/255, blue: 41/255))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 48)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .frame(height: activeHeight, alignment: .top)
        .paperSurface()
        .animation(PaperMotion.animation(.spring(response: 0.28, dampingFraction: 0.84), reduceMotion: reduceMotion), value: detent)
    }
}
