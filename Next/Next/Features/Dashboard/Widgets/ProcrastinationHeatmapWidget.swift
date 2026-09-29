import SwiftUI

struct ProcrastinationHeatmapWidget: View {
    let highFrictionTasks: [TaskItem]
    let onBatchRollover: () -> Void
    let onComplete: (TaskItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Procrastination Heatmap", systemImage: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(Color.red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .layoutPriority(1)
                
                Spacer()

                if !highFrictionTasks.isEmpty {
                    Button(action: onBatchRollover) {
                        Label("Batch Roll to Today", systemImage: "arrow.forward.circle")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.red)
                    }
                    .buttonStyle(.plain)
                }
            }

            if highFrictionTasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.title2)
                        .foregroundStyle(Color.green)
                    Text("No high-friction tasks!")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                VStack(spacing: 8) {
                    ForEach(highFrictionTasks.prefix(4)) { task in
                        frictionRow(task)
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
    }

    @ViewBuilder
    private func frictionRow(_ task: TaskItem) -> some View {
        HStack(spacing: 10) {
            Button(action: { onComplete(task) }) {
                Image(systemName: "circle")
                    .font(.body)
                    .foregroundStyle(Color.red)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(task.displayDescription)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary)

                Text(task.projectTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(task.rolledCount ?? 1)x Rolled")
                .font(.caption2)
                .fontWeight(.bold)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.red.opacity(0.12), in: Capsule())
                .foregroundStyle(Color.red)
        }
        .padding(10)
        .background(Color.red.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
