import SwiftUI

struct PaperIconButton: View {
    let systemName: String
    var fill: Color = .surfaceMuted
    var symbolColor: Color = .inkPrimary
    var accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(symbolColor)
                .frame(width: 44, height: 44)
                .background(fill)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(PaperTheme.emphasisLine, lineWidth: PaperTheme.borderWidth)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
