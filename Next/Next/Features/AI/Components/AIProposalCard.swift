import SwiftUI

struct AIProposalCard: View {
    let proposal: AITaskProposal
    let confirm: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(PaperTheme.emphasisLine, lineWidth: 0.5)
                    .frame(width: 32, height: 32)

                Image(systemName: "checkmark.square")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.inkPrimary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(proposal.displayText)
                    .font(.editorialSans(14, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(2)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(proposal.preferredProjectTitle ?? "General")
                        .font(.organicMono(10, weight: .bold))
                        .foregroundStyle(Color.matcha)

                    Text(proposal.proposedTaskLine)
                        .font(.organicMono(10))
                        .foregroundStyle(Color.inkSecondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            Button(action: confirm) {
                Text("Approve")
                    .font(.editorialSans(12, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(minWidth: 84, minHeight: 44)
                    .background(Color.surfaceSuccess)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.matcha, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.surfaceEditor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        )
    }
}
