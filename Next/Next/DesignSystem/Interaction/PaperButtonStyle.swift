import SwiftUI

struct PaperButtonStyle: ButtonStyle {
    var feedback: (() -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(PaperMotion.interactive, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { wasPressed, isPressed in
                if wasPressed && !isPressed { feedback?() }
            }
    }
}
