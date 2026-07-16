import SwiftUI

struct AIConversationListView: View {
    let conversations: [Conversation]
    let selectedConversationID: UUID?
    let createNewConversation: () -> Void
    let selectConversation: (UUID) -> Void
    let deleteConversation: (UUID) -> Void
    let isResponding: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let isCompact: Bool
    let sendMessage: (String) -> Void
    @State private var isShowingAllConversations = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayedConversations: [Conversation] {
        if isShowingAllConversations || conversations.count <= AIWorkspaceLayout.previewConversationCount {
            return conversations
        }

        return Array(conversations.prefix(AIWorkspaceLayout.previewConversationCount))
    }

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

                PaperIconButton(
                    systemName: "square.and.pencil",
                    accessibilityLabel: "Start a new chat",
                    action: createNewConversation
                )

                AppearanceSettingsButton()
            }
            .padding(.bottom, 6)

            Group {
                if conversations.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "cloud")
                            .font(.system(size: 44, weight: .thin))
                            .foregroundStyle(Color.inkFaint)
                        Text("._.")
                            .font(.organicMono(12, weight: .bold))
                            .foregroundStyle(Color.inkFaint)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(displayedConversations) { conversation in
                                AIConversationListRow(
                                    conversation: conversation,
                                    isSelected: selectedConversationID == conversation.id,
                                    selectConversation: { selectConversation(conversation.id) },
                                    deleteConversation: { deleteConversation(conversation.id) }
                                )
                            }

                            if conversations.count > AIWorkspaceLayout.previewConversationCount {
                                Button {
                                    PaperMotion.perform(.spring(response: 0.28, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                                        isShowingAllConversations.toggle()
                                    }
                                } label: {
                                    Text(
                                        isShowingAllConversations
                                        ? "Show recent"
                                        : "View all (\(conversations.count))"
                                    )
                                    .font(.editorialSans(13, weight: .semibold))
                                    .foregroundStyle(Color.inkSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .safeAreaInset(edge: .bottom, spacing: isCompact ? 12 : 0) {
            if isCompact {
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
}
