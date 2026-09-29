import SwiftUI

struct VaultHealthWidget: View {
    let summary: VaultHealthSummary
    let onCleanVault: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Vault Health", systemImage: "shield.checkerboard")
                    .font(.headline)
                    .foregroundStyle(summary.totalWarnings > 0 ? Color.orange : Color.green)
                
                Spacer()

                if summary.totalWarnings > 0 {
                    Button(action: onCleanVault) {
                        Label("Clean Vault", systemImage: "wand.and.stars")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if summary.totalWarnings == 0 {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.title2)
                        .foregroundStyle(Color.green)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Vault is 100% Healthy")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("No syntax or format warnings detected.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(summary.totalWarnings) warnings across \(summary.taskCountWithWarnings) tasks")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(Array(summary.warningsByType.keys), id: \.self) { warning in
                            HStack {
                                Text(warning.label)
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(summary.warningsByType[warning] ?? 0)")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(Color.orange)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.surfaceMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.line.opacity(0.6), lineWidth: 1)
        )
        .accessibilityIdentifier(
            summary.totalWarnings > 0
                ? "dashboard.vaultHealth.warnings"
                : "dashboard.vaultHealth.clean"
        )
    }
}
