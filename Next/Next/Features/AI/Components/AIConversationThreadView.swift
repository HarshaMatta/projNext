import SwiftUI

struct AIConversationThreadView: View {
    let conversation: Conversation
    @ObservedObject var workspaceStore: WorkspaceStore
    let isInputFocused: Bool
    var showsIndicators = false
    let confirmProposal: (AITaskProposal) -> Void

    @State private var shouldAutoScrollToLatest = true
    @State private var showJumpToLatest = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(showsIndicators: showsIndicators) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(conversation.messages) { message in
                            AIChatMessageBubble(message: message, workspaceStore: workspaceStore, confirmProposal: confirmProposal)
                                // Keep all scroll targets as Strings; mixing UUID and String IDs through
                                // AnyHashable can trigger a SwiftUI type-checker diagnostic failure.
                                .id(message.id.uuidString)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(AIWorkspaceLayout.bottomAnchorID)
                    }
                    .padding(.vertical, 8)
                    .padding(.bottom, AIWorkspaceLayout.composerClearance)
                }
                .nextInteractiveKeyboardDismissal()
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { _ in
                            shouldAutoScrollToLatest = false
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
                .onChange(of: isInputFocused) { _, _ in
                    scrollToBottom(with: proxy, animated: true)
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
                    .padding(.bottom, AIWorkspaceLayout.jumpButtonBottomPadding)
                }
            }
        }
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
