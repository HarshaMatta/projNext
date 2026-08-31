import SwiftUI

struct AILayerWidget: View {
    let tokenUsage: Int
    let tokenLimit: Int
    let usagePercentage: Double
    let pendingProposalCount: Int
    let onOpenAIChat: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("AI Layer & Tokens", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(Color.purple)
                
                Spacer()

                Button(action: onOpenAIChat) {
                    Label("AI Chat", systemImage: "bubble.left.and.bubble.right")
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.purple.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.purple)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Daily Token Usage")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(tokenUsage.formatted()) / \(tokenLimit.formatted())")
                        .font(.caption)
                        .fontWeight(.bold)
                        .monospacedDigit()
                }

                GeometryReader { geo in
                    let fillWidth = max(0, min(geo.size.width, geo.size.width * CGFloat(usagePercentage)))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.surfaceMuted)
                            .frame(height: 6)

                        Capsule()
                            .fill(usagePercentage > 0.8 ? Color.red : Color.purple)
                            .frame(width: fillWidth, height: 6)
                    }
                }
                .frame(height: 6)

                if pendingProposalCount > 0 {
                    HStack {
                        Image(systemName: "tray.full.fill")
                            .font(.caption)
                            .foregroundStyle(Color.purple)
                        Text("\(pendingProposalCount) pending AI proposals ready for review")
                            .font(.caption2)
                            .fontWeight(.medium)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(12)
            .background(Color.purple.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
        .background(Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.line.opacity(0.6), lineWidth: 1)
        )
    }
}
