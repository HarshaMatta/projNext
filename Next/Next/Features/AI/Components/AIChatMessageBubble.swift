import SwiftUI

struct AIChatMessageBubble: View {
    let message: ChatMessage
    let confirmProposal: (AITaskProposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(senderLabel)
                    .font(.organicMono(11, weight: .bold))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.organicMono(10))
                    .foregroundStyle(Color.inkSecondary)
            }

            Text(message.text)
                .font(.editorialSans(15))
                .foregroundStyle(Color.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            if message.text.contains("xcodebuild") || message.text.contains("build passes") {
                AICommandCodeBlock(command: AIWorkspaceLayout.verificationCommand)
            }

            if let proposal = message.proposal {
                AIProposalCard(proposal: proposal) {
                    confirmProposal(proposal)
                }
            }

            HStack {
                PaperIconButton(
                    systemName: "doc.on.doc",
                    fill: Color.surfaceEditor,
                    accessibilityLabel: "Copy message"
                ) {
                    AIWorkspacePasteboard.copy(message.text)
                    AIWorkspaceHaptics.selection()
                }

                Spacer()
            }
        }
        .padding(14)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        )
    }

    private var senderLabel: String {
        switch message.sender {
        case .user: "You"
        case .assistant: "Assistant"
        case .system: "System"
        }
    }
}
