import SwiftUI

struct AIProposalCard: View {
    let proposal: AITaskProposal
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Proposed task", systemImage: "checkmark.square")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Button(action: confirm) {
                    Text("Approve")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.surfaceSuccess, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Text(proposal.displayText)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.inkPrimary)
                .lineLimit(2)

            Text("\(proposal.preferredProjectTitle ?? "General")  ·  \(proposal.proposedTaskLine)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Color.inkSecondary)
                .lineLimit(2)
        }
        .padding(12)
        .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        }
    }
}
