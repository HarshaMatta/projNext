import SwiftUI

struct AIConversationListRow: View {
    let chat: ChatSession
    let deleteConversation: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "message")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentPill)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(chat.title)
                        .font(.system(.body, design: .serif, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 8)

                    Text(chat.relativeTimestamp)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if !chat.preview.isEmpty {
                    Text(chat.preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: deleteConversation) {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            Button(role: .destructive, action: deleteConversation) {
                Label("Delete Chat", systemImage: "trash")
            }
        }
    }
}
