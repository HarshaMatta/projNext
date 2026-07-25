import SwiftUI

struct AIChatMessageBubble: View {
    let message: ChatMessage
    @ObservedObject var workspaceStore: WorkspaceStore
    let confirmProposal: (AITaskProposal) -> Void

    @State private var isHovered = false

    var body: some View {
        Group {
            if message.sender == .user {
                messageContent
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .background(Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: 440, alignment: .trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                messageContent
                    .padding(.vertical, 10)
                    .padding(.leading, 14)
                    .padding(.trailing, 16)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.accentPill)
                            .frame(width: 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var messageContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(senderLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10))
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
                AIProposalCardView(proposal: proposal, workspaceStore: workspaceStore) { selectedProposal in
                    confirmProposal(selectedProposal)
                }
            }
        }
    }

    private var senderLabel: String {
        switch message.sender {
        case .user: "You"
        case .assistant: "Assistant"
        case .system: "System"
        }
    }
}
