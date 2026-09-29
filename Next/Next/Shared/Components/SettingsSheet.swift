import SwiftUI

/// The single settings surface for appearance preferences and on-device AI provider credentials.
struct SettingsSheet: View {
    var onAIConfigurationChanged: () -> Void = {}
    @EnvironmentObject private var appearanceController: AppearanceController
    @EnvironmentObject private var walkthroughController: WalkthroughController
    @Environment(\.dismiss) private var dismiss
    @StateObject private var aiConnectionCoordinator = AIConnectionCoordinator()

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                header

                Text("Appearance")
                    .font(.literarySerif(21, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                VStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        appearanceOption(mode)
                    }
                }

                LocationThemeCarouselPicker()

                Text("AI Model & API Keys")
                    .font(.literarySerif(21, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                AIConnectionAssistantView(coordinator: aiConnectionCoordinator)

                Text("Walkthrough & Feedback")
                    .font(.literarySerif(21, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Button(action: {
                    dismiss()
                    walkthroughController.onboardingManager.resetTutorial()
                }) {
                    Label("Replay getting started tour", systemImage: "arrow.counterclockwise")
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
                }
                .buttonStyle(.plain)

                Link(destination: URL(string: "https://form.typeform.com/to/X2cU7AYA")!) {
                    Label("Give Feedback", systemImage: "bubble.right")
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
                }
                .buttonStyle(.plain)

                Text("Privacy & Support")
                    .font(.literarySerif(21, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Link(destination: URL(string: "https://harshamatta.github.io/projNext/privacy/")!) {
                    settingsLinkLabel("Privacy Policy", systemImage: "hand.raised")
                }
                .buttonStyle(.plain)

                Link(destination: URL(string: "https://harshamatta.github.io/projNext/support/")!) {
                    settingsLinkLabel("Support", systemImage: "questionmark.circle")
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
        .background(Color.canvas)
        .onChange(of: aiConnectionCoordinator.state) { _, state in
            switch state {
            case .connected, .notConfigured, .enteringKey, .failed:
                onAIConfigurationChanged()
            case .checkingAppleIntelligence, .validating:
                break
            }
        }
    }

    private func settingsLinkLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.editorialSans(15, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings")
                    .font(.literarySerif(30, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Personalize Next and securely connect an AI provider.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
            }

            Spacer(minLength: 12)

            PaperIconButton(
                systemName: "xmark",
                fill: .surfaceEditor,
                symbolColor: .inkMuted,
                accessibilityLabel: "Close settings"
            ) {
                dismiss()
            }
        }
    }

    private func appearanceOption(_ mode: AppearanceMode) -> some View {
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

                    Text(appearanceDescription(for: mode))
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer(minLength: 0)

                Image(systemName: appearanceController.mode == mode ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(appearanceController.mode == mode ? Color.selectionAccent : Color.inkFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperSurface(
                fill: appearanceController.mode == mode ? Color.surfaceAccentSelected : Color.surfaceMuted,
                stroke: appearanceController.mode == mode ? Color.selectionAccent : PaperTheme.emphasisLine,
                shadow: false
            )
        }
        .buttonStyle(.plain)
    }

    private func appearanceDescription(for mode: AppearanceMode) -> String {
        switch mode {
        case .system: "Match the current device appearance."
        case .light: "Keep the warm daytime paper theme."
        case .dark: "Use the warm night paper theme everywhere."
        }
    }
}
