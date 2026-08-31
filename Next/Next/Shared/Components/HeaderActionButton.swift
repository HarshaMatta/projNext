import SwiftUI

struct HeaderActionButton: View {
    let systemName: String
    var accessibilityLabel: String
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isDisabled ? Color.inkMuted.opacity(0.4) : Color.inkMuted)
                .frame(width: 38, height: 38)
                .background(Color.surfaceEditor)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .paperControlBorder(
                    RoundedRectangle(cornerRadius: 12, style: .continuous),
                    stroke: PaperTheme.emphasisLine
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(accessibilityLabel)
    }
}
