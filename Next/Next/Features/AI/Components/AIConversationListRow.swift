import SwiftUI

struct AIConversationListRow: View {
    let chat: ChatSession
    var isSelected: Bool = false
    let deleteConversation: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "message")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(proposalAccentColor)
                .frame(width: 18)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(chat.title)
                        .font(.editorialSans(14, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 8)

                    Text(chat.relativeTimestamp)
                        .font(.organicMono(10, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                        .lineLimit(1)
                }

                if !chat.preview.isEmpty {
                    Text(chat.preview)
                        .font(.editorialSans(13))
                        .foregroundStyle(previewColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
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

    private var proposalAccentColor: Color {
        switch chat.proposalStatus {
        case .needsReview: Color.warning
        case .ready: Color.accentProposed
        case .applied, .dismissed: Color.inkMuted
        case nil: Color.accentPill
        }
    }

    private var previewColor: Color {
        if case .needsReview = chat.proposalStatus { return Color.warning }
        return Color.inkSecondary
    }
}
