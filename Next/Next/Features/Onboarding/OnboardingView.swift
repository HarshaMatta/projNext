import SwiftUI

struct OnboardingView: View {
    var selectionMessage: String? = nil
    let linkWorkspace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            WorkspaceHeader(
                title: "Welcome to Next",
                detail: "A local-first space for your Markdown tasks, schedule, and AI-assisted planning."
            ) {
                AppearanceSettingsButton()
            }

            Label("Your workspace stays in your folder. Next only updates changes you approve.", systemImage: "lock.shield")
                .font(.editorialSans(14, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .padding(12)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)

            VStack(alignment: .leading, spacing: 8) {
                Text("A quick tour, once you’re connected")
                    .font(.literarySerif(18, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Capture a task, place it on your calendar, then see how AI proposals keep you in control.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
            }

            Button(action: linkWorkspace) {
                Label("Choose workspace folder", systemImage: "folder.badge.plus")
                    .font(.editorialSans(15, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .paperSurface(stroke: PaperTheme.emphasisLine)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.chooseWorkspace")

            if let selectionMessage {
                Label(selectionMessage, systemImage: "info.circle")
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .accessibilityIdentifier("onboarding.workspaceSelectionMessage")
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .paperCardStyle()
        .padding(.horizontal, 20)
    }
}
