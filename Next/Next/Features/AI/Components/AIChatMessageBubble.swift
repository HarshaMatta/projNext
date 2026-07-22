import SwiftUI

struct AIChatMessageBubble: View {
    let message: ChatMessage
    let confirmProposal: (AITaskProposal) -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(senderLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Color.inkSecondary)

                if isHovered {
                    Button {
                        AIWorkspacePasteboard.copy(message.text)
                        AIWorkspaceHaptics.selection()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.inkMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy message")
                    .transition(.opacity)
                }
            }

            if !message.text.isEmpty {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            if message.text.contains("xcodebuild") || message.text.contains("build passes") {
                AICommandCodeBlock(command: AIWorkspaceLayout.verificationCommand)
            }

            if let proposal = message.proposal {
                AIProposalCard(proposal: proposal) {
                    confirmProposal(proposal)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var senderLabel: String {
        switch message.sender {
        case .user: "You"
        case .assistant: "Assistant"
        case .system: "System"
        }
    }
}
