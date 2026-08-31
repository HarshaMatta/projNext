import SwiftUI

struct AIConversationListView: View {
    let conversations: [Conversation]
    @ObservedObject var workspaceStore: WorkspaceStore
    @Binding var selectedConversationID: UUID?
    let startNewConversation: () -> Void
    let selectConversation: (UUID) -> Void
    let deleteConversation: (UUID) -> Void
    let isResponding: Bool
    let isAvailable: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let isCompact: Bool
    let sendMessage: (String) -> Void
    @State private var searchText = ""

    private var visibleConversations: [Conversation] {
        let nonEmpty = conversations.filter { !$0.messages.isEmpty }
        let query = searchText.normalizedWhitespace()
        guard !query.isEmpty else { return nonEmpty }
        return nonEmpty.filter { conversation in
            conversation.title.localizedCaseInsensitiveContains(query)
                || conversation.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Chats")
                    .font(.literarySerif(18, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer()

                Button(action: startNewConversation) {
                    Label("New chat", systemImage: "square.and.pencil")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(width: 28, height: 28)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!isAvailable)
                .help("New chat")
                .accessibilityLabel("New chat")
                .accessibilityIdentifier("ai.sidebar.newChat")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            TextField("Search chats", text: $searchText)
                .textFieldStyle(.plain)
                .font(.editorialSans(12))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .accessibilityIdentifier("ai.sidebar.search")

            Divider().overlay(PaperTheme.softLine)

            if visibleConversations.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: searchText.isEmpty ? "message" : "magnifyingglass")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Color.inkMuted)
                    Text(searchText.isEmpty ? "Your conversations will appear here" : "No matching chats")
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("ai.sidebar.empty")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(visibleConversations.map(chatSession(for:))) { chat in
                            Button {
                                selectedConversationID = chat.id
                                selectConversation(chat.id)
                            } label: {
                                conversationCard(for: chat)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open chat: \(chat.title)")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .background(Color.sidebarShade)
                .nextInteractiveKeyboardDismissal()
            }
        }
        .background(Color.sidebarShade)
        .modifier(CompactComposerInset(
            isCompact: isCompact,
            isResponding: isResponding,
            isAvailable: isAvailable,
            composerFocus: composerFocus,
            draftResetSeed: draftResetSeed,
            sendMessage: sendMessage
        ))
    }

    private func conversationCard(for chat: ChatSession) -> some View {
        let isSelected = chat.id == selectedConversationID

        return HStack(alignment: .center, spacing: 8) {
            AIConversationListRow(
                chat: chat,
                isSelected: isSelected,
                deleteConversation: { deleteConversation(chat.id) }
            )

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkMuted)
                .padding(.trailing, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Color.surfaceElevated : Color.surface,
            in: RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous)
                .stroke(isSelected ? PaperTheme.emphasisLine : PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                .allowsHitTesting(false)
        }
        .shadow(color: isSelected ? PaperTheme.shadow.opacity(0.5) : PaperTheme.shadow, radius: 2, x: 0, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous))
    }

    private func chatSession(for conversation: Conversation) -> ChatSession {
        ChatSession(
            conversation: conversation,
            knownProjects: workspaceStore.projectTitles,
            currentTasks: workspaceStore.aiRoutableTasks
        )
    }
}

private struct CompactComposerInset: ViewModifier {
    let isCompact: Bool
    let isResponding: Bool
    let isAvailable: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        if isCompact {
            content.safeAreaInset(edge: .bottom, spacing: 12) {
                AIMessageComposer(
                    isResponding: isResponding,
                    isAvailable: isAvailable,
                    placeholder: "Ask Next about your workspace...",
                    composerFocus: composerFocus,
                    draftResetSeed: draftResetSeed,
                    sendMessage: sendMessage
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .background(Color.surfaceOverlay)
            }
        } else {
            content
        }
        #endif
    }
}
