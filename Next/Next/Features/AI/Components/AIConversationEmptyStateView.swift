import SwiftUI

struct AIConversationEmptyStateView: View {
    let isResponding: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void

    var body: some View {
        WorkspaceScreenShell(
            spacing: 12,
            horizontalPadding: 16,
            topPadding: 16,
            bottomPadding: AIWorkspaceLayout.defaultBottomPadding
        ) {
            HStack {
                Text("AI Chat")
                    .font(.literarySerif(32, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer()

                AppearanceSettingsButton()
            }
            .padding(.bottom, 6)

            VStack(spacing: 8) {
                Image(systemName: "cloud")
                    .font(.system(size: 64, weight: .thin))
                    .foregroundStyle(Color.inkFaint)
                Text("._.")
                    .font(.organicMono(14, weight: .bold))
                    .foregroundStyle(Color.inkFaint)

                Text("Type a prompt below to start a new chat.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                composerFocus.wrappedValue = false
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 12) {
            AIMessageComposer(
                isResponding: isResponding,
                placeholder: "Do anything",
                composerFocus: composerFocus,
                draftResetSeed: draftResetSeed,
                sendMessage: sendMessage
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(Color.surfaceOverlay)
        }
    }
}
