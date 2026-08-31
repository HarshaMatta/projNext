import SwiftUI

struct AppearanceSettingsButton: View {
    @EnvironmentObject private var appearanceController: AppearanceController

    var body: some View {
        Button {
            appearanceController.presentSettings()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.inkMuted)
                .frame(width: 38, height: 38)
                .background(Color.surfaceEditor)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .paperControlBorder(
                    RoundedRectangle(cornerRadius: 12, style: .continuous),
                    stroke: PaperTheme.emphasisLine
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open settings")
        .accessibilityValue(accessibilityValue)
        .sensoryFeedback(.impact(weight: .light), trigger: appearanceController.isSettingsPresented)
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
