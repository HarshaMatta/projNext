import SwiftUI

struct AIConversationDetailView: View {
    let conversation: Conversation
    let isResponding: Bool
    let backAction: (() -> Void)?
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void
    let confirmProposal: (AITaskProposal) -> Void
    let startNewConversation: () -> Void

    var body: some View {
        WorkspaceScreenShell(
            spacing: 12,
            horizontalPadding: 16,
            topPadding: 16,
            bottomPadding: AIWorkspaceLayout.defaultBottomPadding
        ) {
            HStack(spacing: 12) {
                if let backAction {
                    PaperIconButton(
                        systemName: "chevron.left",
                        accessibilityLabel: "Back to chats",
                        action: backAction
                    )
                }

                Text(conversation.title)
                    .font(.literarySerif(20, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(2)

                Spacer(minLength: 0)

                PaperIconButton(
                    systemName: "square.and.pencil",
                    accessibilityLabel: "Start a new chat",
                    action: startNewConversation
                )

                AppearanceSettingsButton()
            }
            .padding(.bottom, 6)

            AIConversationThreadView(
                conversation: conversation,
                confirmProposal: confirmProposal
            )
        }
        .safeAreaInset(edge: .bottom, spacing: 12) {
            AIMessageComposer(
                isResponding: isResponding,
                placeholder: "Ask for follow-up changes",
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
