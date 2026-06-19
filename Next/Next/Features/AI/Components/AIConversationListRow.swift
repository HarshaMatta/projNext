import SwiftUI

struct AIConversationListRow: View {
    let conversation: Conversation
    let isSelected: Bool
    let selectConversation: () -> Void
    let deleteConversation: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: selectConversation) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(conversation.title)
                            .font(.editorialSans(15, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .lineLimit(2)

                        Text(conversation.updatedAt.relativeTimestampLabel)
                            .font(.organicMono(10, weight: .bold))
                            .foregroundStyle(Color.inkSecondary)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .padding(.horizontal, 14)
                .background(isSelected ? Color.surfaceSuccess : Color.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(PaperTheme.softLine, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)

            PaperIconButton(
                systemName: "trash",
                fill: Color.surfaceMuted,
                symbolColor: Color.inkMuted,
                accessibilityLabel: "Delete conversation",
                action: deleteConversation
            )
        }
    }
}
