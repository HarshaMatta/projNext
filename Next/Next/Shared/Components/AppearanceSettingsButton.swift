import SwiftUI

struct AppearanceSettingsButton: View {
    @EnvironmentObject private var appearanceController: AppearanceController

    var body: some View {
        Button {
            appearanceController.presentSettings()
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 38, height: 38)
                    .background(Color.surfaceEditor)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(PaperTheme.emphasisLine, lineWidth: PaperTheme.borderWidth)
                    )

                if let indicatorColor = indicatorColor {
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .stroke(Color.surfaceEditor, lineWidth: 1.5)
                        )
                        .offset(x: 1, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open appearance settings")
        .accessibilityValue(accessibilityValue)
    }

    private var indicatorColor: Color? {
        switch appearanceController.mode {
        case .system:
            return nil
        case .light:
            return .accentPill
        case .dark:
            return .matcha
        }
    }

    private var accessibilityValue: String {
        appearanceController.mode.title
    }
}
