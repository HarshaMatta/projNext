import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// An intrinsic-height capture panel with a deliberately light background scrim.
struct QuickCaptureOverlay<Content: View>: View {
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let content: Content

    init(isPresented: Binding<Bool>, @ViewBuilder content: () -> Content) {
        _isPresented = isPresented
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if isPresented {
                Color.black.opacity(0.15)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .transition(.opacity)

                content
                    .frame(maxWidth: .infinity)
                    .background(panelFill)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(PaperTheme.line, lineWidth: PaperTheme.borderWidth)
                            .allowsHitTesting(false)
                    )
                    .safeAreaPadding(.bottom)
                    .transition(
                        PaperMotion.transition(
                            .move(edge: .bottom).combined(with: .opacity),
                            reduceMotion: reduceMotion
                        )
                    )
            }
        }
        .animation(
            PaperMotion.animation(PaperMotion.interactive, reduceMotion: reduceMotion),
            value: isPresented
        )
        .onChange(of: isPresented) { _, presented in
            if presented { HapticFeedbackEngine.shared.composerExpansion() }
        }
        .zIndex(100)
    }

    private var panelFill: Color {
        Color.surfaceElevated
    }

    private func dismiss() {
        PaperMotion.perform(.spring(response: 0.32, dampingFraction: 0.86), reduceMotion: reduceMotion) {
            isPresented = false
        }
    }
}
