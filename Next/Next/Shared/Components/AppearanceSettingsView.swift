import SwiftUI

struct AppearanceSettingsView: View {
    @EnvironmentObject private var appearanceController: AppearanceController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Appearance")
                            .font(.literarySerif(30, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)

                        Text("Choose whether Next follows the system or stays in a fixed appearance.")
                            .font(.editorialSans(15))
                            .foregroundStyle(Color.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    PaperIconButton(
                        systemName: "xmark",
                        fill: .surfaceEditor,
                        symbolColor: .inkMuted,
                        accessibilityLabel: "Close appearance settings"
                    ) {
                        dismiss()
                    }
                }

                VStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button {
                            appearanceController.mode = mode
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mode.symbolName)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(Color.inkPrimary)
                                    .frame(width: 30)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mode.title)
                                        .font(.editorialSans(16, weight: .semibold))
                                        .foregroundStyle(Color.inkPrimary)

                                    Text(description(for: mode))
                                        .font(.editorialSans(13))
                                        .foregroundStyle(Color.inkSecondary)
                                }

                                Spacer(minLength: 0)

                                Image(systemName: appearanceController.mode == mode ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(appearanceController.mode == mode ? Color.matcha : Color.inkFaint)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .paperSurface(
                                fill: appearanceController.mode == mode ? Color.surfaceSuccess : Color.surfaceMuted,
                                stroke: appearanceController.mode == mode ? Color.matcha : PaperTheme.emphasisLine,
                                shadow: false
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
        }
        .background(Color.canvas)
    }

    private func description(for mode: AppearanceMode) -> String {
        switch mode {
        case .system:
            return "Match the current device appearance."
        case .light:
            return "Keep the warm daytime paper theme."
        case .dark:
            return "Use the warm night paper theme everywhere."
        }
    }
}
