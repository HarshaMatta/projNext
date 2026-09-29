import SwiftUI

struct AIConversationThreadView: View {
    let conversation: Conversation
    @ObservedObject var workspaceStore: WorkspaceStore
    let isInputFocused: Bool
    var showsIndicators = false
    let confirmProposal: (AITaskProposal) async -> Bool
    let discardProposal: (UUID) -> Void
    let regenerateProposal: (UUID) async -> Bool
    let retryMessage: (UUID) -> Void

    @State private var shouldAutoScrollToLatest = true
    @State private var showJumpToLatest = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(showsIndicators: showsIndicators) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(conversation.messages) { message in
                            AIChatMessageBubble(
                                message: message,
                                workspaceStore: workspaceStore,
                                confirmProposal: confirmProposal,
                                discardProposal: discardProposal,
                                regenerateProposal: regenerateProposal,
                                retryMessage: retryMessage
                            )
                                // Keep all scroll targets as Strings; mixing UUID and String IDs through
                                // AnyHashable can trigger a SwiftUI type-checker diagnostic failure.
                                .id(message.id.uuidString)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(AIWorkspaceLayout.bottomAnchorID)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                }
                .nextInteractiveKeyboardDismissal()
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { _, _ in
                    shouldAutoScrollToLatest = false
                }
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
                .onChange(of: isInputFocused) { _, _ in
                    scrollToBottom(with: proxy, animated: true)
                }

                if showJumpToLatest {
                    Button {
                        shouldAutoScrollToLatest = true
                        scrollToBottom(with: proxy, animated: true)
                        showJumpToLatest = false
                        HapticFeedbackEngine.shared.selectionChanged()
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
                    .padding(.bottom, AIWorkspaceLayout.jumpButtonBottomPadding)
                }
            }
        }
        .background(Color.surfaceMuted)
        .id(conversation.id)
    }

    private func scrollToBottom(with proxy: ScrollViewProxy, animated: Bool) {
        let latestMessageID = conversation.messages.last?.id.uuidString ?? AIWorkspaceLayout.bottomAnchorID

        if animated && !reduceMotion {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                proxy.scrollTo(latestMessageID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(latestMessageID, anchor: .bottom)
        }
    }
}
