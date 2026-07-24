import SwiftUI

struct AIConversationListView: View {
    let conversations: [Conversation]
    @Binding var selectedConversationID: UUID?
    let selectConversation: (UUID) -> Void
    let deleteConversation: (UUID) -> Void
    let isResponding: Bool
    let isAvailable: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let isCompact: Bool
    let sendMessage: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("AI Chat")
                    .font(.literarySerif(32, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)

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
                List(selection: $selectedConversationID) {
                    ForEach(conversations.map(ChatSession.init(conversation:))) { chat in
                        AIConversationListRow(
                            chat: chat,
                            deleteConversation: { deleteConversation(chat.id) }
                        )
                        .tag(chat.id)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.inset)
                .tint(Color.selectionAccent)
                .scrollContentBackground(.hidden)
                .background(Color.canvas)
                .nextInteractiveKeyboardDismissal()
                .onChange(of: selectedConversationID) { _, conversationID in
                    guard let conversationID else { return }
                    selectConversation(conversationID)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: isCompact ? 12 : 0) {
            if isCompact {
                AIMessageComposer(
                    isResponding: isResponding,
                    isAvailable: isAvailable,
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
