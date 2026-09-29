import SwiftUI

struct AIChatMessageBubble: View {
    let message: ChatMessage
    @ObservedObject var workspaceStore: WorkspaceStore
    let confirmProposal: (AITaskProposal) async -> Bool
    let discardProposal: (UUID) -> Void
    let regenerateProposal: (UUID) async -> Bool
    let retryMessage: (UUID) -> Void

    @State private var proposalForReview: AITaskProposal?

    var body: some View {
        HStack {
            if message.sender == .user {
                Spacer(minLength: 40)
                userMessage
            } else if let proposal = message.proposal {
                proposalMessage(proposal)
                Spacer(minLength: 40)
            } else {
                assistantMessage
                Spacer(minLength: 40)
            }
        }
        .padding(.vertical, 6)
        .sheet(item: $proposalForReview) { proposal in
            AIProposalReviewSheet(
                proposal: proposal,
                workspaceStore: workspaceStore,
                confirmProposal: confirmProposal,
                regenerateProposal: regenerateProposal
            )
        }
    }

    private var userMessage: some View {
        messageBody
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.selectionAccent.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.selectionAccent.opacity(0.28), lineWidth: PaperTheme.borderWidth)
            )
            .frame(maxWidth: AIWorkspaceLayout.messageMaximumWidth, alignment: .trailing)
    }

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 8) {
            messageBody

            if let failure = message.failure, failure.allowsRetry {
                Button {
                    retryMessage(message.id)
                } label: {
                    Text("Retry")
                        .font(.editorialSans(11, weight: .medium))
                        .foregroundStyle(Color.selectionAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.selectionAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Color.selectionAccent.opacity(0.3), lineWidth: PaperTheme.borderWidth)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.surfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
        )
        .frame(maxWidth: AIWorkspaceLayout.messageMaximumWidth, alignment: .leading)
    }

    private func proposalMessage(_ proposal: AITaskProposal) -> some View {
        AIProposalSummaryCard(
            proposal: proposal,
            workspaceStore: workspaceStore,
            review: { proposalForReview = proposal },
            discard: { discardProposal(proposal.id) }
        )
        .frame(maxWidth: AIWorkspaceLayout.messageMaximumWidth, alignment: .leading)
    }

    private var messageBody: some View {
        let alignment: HorizontalAlignment = message.sender == .user ? .trailing : .leading

        return VStack(alignment: alignment, spacing: 4) {
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.editorialSans(14, weight: .regular))
                    .foregroundStyle(Color.inkPrimary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            }

            if message.text.contains("xcodebuild") || message.text.contains("build passes") {
                AICommandCodeBlock(command: AIWorkspaceLayout.verificationCommand)
            }

            Text(message.timestamp.relativeTimestampLabel)
                .font(.caption2)
                .foregroundStyle(Color.inkMuted)
        }
    }
}

private struct AIProposalReviewSheet: View {
    let proposal: AITaskProposal
    @ObservedObject var workspaceStore: WorkspaceStore
    let confirmProposal: (AITaskProposal) async -> Bool
    let regenerateProposal: (UUID) async -> Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AIProposalCardView(
                proposal: proposal,
                workspaceStore: workspaceStore,
                confirm: confirmProposal,
                regenerate: { await regenerateProposal(proposal.id) },
                close: { dismiss() }
            )
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #elseif os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }
}
