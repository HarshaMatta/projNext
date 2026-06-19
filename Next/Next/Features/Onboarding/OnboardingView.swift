import SwiftUI

struct OnboardingView: View {
    let linkWorkspace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            WorkspaceHeader(
                title: "Project-Next",
                detail: "Link an iCloud Drive or local workspace folder to enable bookmark-backed vault parsing, scheduling, and AI proposal routing."
            ) {
                AppearanceSettingsButton()
            }

            Button(action: linkWorkspace) {
                Text("Link Local Workspace Folder")
                    .font(.editorialSans(15, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .paperSurface(stroke: PaperTheme.emphasisLine)
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: 420)
        .paperCardStyle()
        .padding(.horizontal, 20)
    }
}
