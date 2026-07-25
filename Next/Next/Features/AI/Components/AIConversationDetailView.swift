import SwiftUI

struct AIConversationDetailView: View {
    let conversation: Conversation
    @ObservedObject var workspaceStore: WorkspaceStore
    let isResponding: Bool
    let isAvailable: Bool
    let backAction: (() -> Void)?
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void
    let confirmProposal: (AITaskProposal) -> Void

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
            }
            .padding(.bottom, 6)

            AIConversationThreadView(
                conversation: conversation,
                workspaceStore: workspaceStore,
                isInputFocused: composerFocus.wrappedValue,
                confirmProposal: confirmProposal
            )
        }
        .safeAreaInset(edge: .bottom, spacing: 12) {
            AIMessageComposer(
                isResponding: isResponding,
                isAvailable: isAvailable,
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
