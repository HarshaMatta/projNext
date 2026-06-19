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

    @State private var shouldAutoScrollToLatest = true
    @State private var showJumpToLatest = false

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

            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 14) {
                            ForEach(conversation.messages) { message in
                                AIChatMessageBubble(message: message, confirmProposal: confirmProposal)
                                    .id(message.id)
                            }

                            Color.clear
                                .frame(height: 1)
                                .id(AIWorkspaceLayout.bottomAnchorID)
                        }
                        .padding(.vertical, 8)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { _ in
                                if shouldAutoScrollToLatest {
                                    shouldAutoScrollToLatest = false
                                }
                            }
                    )
                    .onAppear {
                        shouldAutoScrollToLatest = true
                        scrollToBottom(with: proxy, animated: false)
                        showJumpToLatest = false
                    }
                    .onChange(of: conversation.messages.count) { _, _ in
                        if shouldAutoScrollToLatest {
                            scrollToBottom(with: proxy, animated: true)
                            showJumpToLatest = false
                        } else {
                            showJumpToLatest = true
                        }
                    }

                    if showJumpToLatest {
                        Button {
                            shouldAutoScrollToLatest = true
                            scrollToBottom(with: proxy, animated: true)
                            showJumpToLatest = false
                            AIWorkspaceHaptics.selection()
                        } label: {
                            HStack(spacing: 6) {
                                Text("Jump to latest")
                                    .font(.editorialSans(12, weight: .bold))
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .paperSurface(
                                fill: Color.surfaceElevated,
                                stroke: PaperTheme.emphasisLine,
                                shadow: true
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 4)
                        .padding(.bottom, 8)
                    }
                }
            }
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

    private func scrollToBottom(with proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo(AIWorkspaceLayout.bottomAnchorID, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(AIWorkspaceLayout.bottomAnchorID, anchor: .bottom)
            }
        }
    }
}
