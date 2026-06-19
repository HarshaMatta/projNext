import SwiftUI

struct AIWorkspaceView: View {
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isComposerFocused: Bool
    @State private var draftResetSeed = UUID()

    private var isCompact: Bool {
        horizontalSizeClass == .compact
    }

    private var selectedConversation: Conversation? {
        aiWorkspaceStore.selectedConversation
    }

    var body: some View {
        VStack(spacing: 0) {
            // Local-first disclosure — required for App Store compliance (Guideline 2.3)
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text("Responses use local heuristics. No data leaves your device.")
                    .font(.editorialSans(11))
            }
            .foregroundStyle(Color.inkSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surfaceMuted)

            Group {
                if isCompact {
                    compactBody
                } else {
                    regularBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.canvas)
    }

    private var regularBody: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                AIConversationListView(
                    conversations: aiWorkspaceStore.conversations,
                    selectedConversationID: aiWorkspaceStore.selectedConversationID,
                    createNewConversation: startNewConversation,
                    selectConversation: openConversation(id:),
                    deleteConversation: deleteConversation(id:),
                    isResponding: aiWorkspaceStore.respondingConversationID != nil,
                    composerFocus: $isComposerFocused,
                    draftResetSeed: draftResetSeed,
                    isCompact: false,
                    sendMessage: sendMessage
                )
                .frame(width: sidebarWidth(for: geometry.size.width))
                .background(Color.canvas)
                .overlay(
                    Rectangle()
                        .fill(PaperTheme.softLine)
                        .frame(width: 0.5),
                    alignment: .trailing
                )

                detailPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var compactBody: some View {
        Group {
            if let conversation = selectedConversation {
                AIConversationDetailView(
                    conversation: conversation,
                    isResponding: aiWorkspaceStore.isResponding(in: conversation.id),
                    backAction: closeActiveConversation,
                    composerFocus: $isComposerFocused,
                    draftResetSeed: draftResetSeed,
                    sendMessage: { sendMessage($0, in: conversation.id) },
                    confirmProposal: { proposal in
                        confirmProposal(proposal, in: conversation.id)
                    },
                    startNewConversation: startNewConversation
                )
            } else {
                AIConversationListView(
                    conversations: aiWorkspaceStore.conversations,
                    selectedConversationID: aiWorkspaceStore.selectedConversationID,
                    createNewConversation: startNewConversation,
                    selectConversation: openConversation(id:),
                    deleteConversation: deleteConversation(id:),
                    isResponding: aiWorkspaceStore.respondingConversationID != nil,
                    composerFocus: $isComposerFocused,
                    draftResetSeed: draftResetSeed,
                    isCompact: true,
                    sendMessage: sendMessage
                )
            }
        }
    }

    @ViewBuilder
    private var detailPanel: some View {
        if let conversation = selectedConversation {
            AIConversationDetailView(
                conversation: conversation,
                isResponding: aiWorkspaceStore.isResponding(in: conversation.id),
                backAction: nil,
                composerFocus: $isComposerFocused,
                draftResetSeed: draftResetSeed,
                sendMessage: { sendMessage($0, in: conversation.id) },
                confirmProposal: { proposal in
                    confirmProposal(proposal, in: conversation.id)
                },
                startNewConversation: startNewConversation
            )
        } else {
            AIConversationEmptyStateView(
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                composerFocus: $isComposerFocused,
                draftResetSeed: draftResetSeed,
                sendMessage: sendMessage
            )
        }
    }

    private func sidebarWidth(for availableWidth: CGFloat) -> CGFloat {
        let proportion = dynamicTypeSize.isAccessibilitySize ? 0.42 : 0.34
        let idealWidth = availableWidth * proportion
        return min(max(idealWidth, AIWorkspaceLayout.minimumSidebarWidth), AIWorkspaceLayout.maximumSidebarWidth)
    }

    private func openConversation(id: UUID) {
        isComposerFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.selectConversation(id: id)
        AIWorkspaceHaptics.selection()
    }

    private func deleteConversation(id: UUID) {
        isComposerFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.deleteConversation(id: id)
    }

    private func startNewConversation() {
        isComposerFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.prepareForNewConversation()
        AIWorkspaceHaptics.impact(.medium)

        Task { @MainActor in
            isComposerFocused = true
        }
    }

    private func closeActiveConversation() {
        isComposerFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.prepareForNewConversation()
    }

    private func sendMessage(_ prompt: String) {
        Task {
            await aiWorkspaceStore.sendMessage(prompt, using: workspaceStore)
        }
    }

    private func sendMessage(_ prompt: String, in conversationID: UUID) {
        Task {
            await aiWorkspaceStore.sendMessage(prompt, in: conversationID, using: workspaceStore)
        }
    }

    private func confirmProposal(_ proposal: AITaskProposal, in conversationID: UUID) {
        AIWorkspaceHaptics.impact(.medium)
        aiWorkspaceStore.confirmProposal(proposal, in: conversationID, using: workspaceStore)
        AIWorkspaceHaptics.notification(.success)
    }
}
