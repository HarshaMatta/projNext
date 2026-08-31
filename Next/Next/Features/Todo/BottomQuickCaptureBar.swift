import SwiftUI

/// The compact To-do capture affordance displayed immediately above the workspace dock.
struct BottomQuickCaptureBar: View {
    let presentCaptureSheet: () -> Void

    var body: some View {
        Button(action: presentCaptureSheet) {
            HStack(spacing: 12) {
                Text("Add a task...")
                    .font(.editorialSans(16, weight: .medium))
                    .foregroundStyle(Color.inkMuted)

                Spacer(minLength: 0)

                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(width: 40, height: 40)
                    .background(Color.surfaceMuted, in: Circle())
                    .overlay(Circle().stroke(PaperTheme.emphasisLine, lineWidth: PaperTheme.borderWidth))
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .paperCardStyle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a task")
    }
}
