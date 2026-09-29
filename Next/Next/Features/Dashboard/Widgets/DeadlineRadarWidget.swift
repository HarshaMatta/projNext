import SwiftUI

struct DeadlineRadarWidget: View {
    let deadlineTasks: [DeadlineTaskItem]
    let onComplete: (TaskItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Deadline Radar", systemImage: "clock.badge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .layoutPriority(1)
                
                Spacer()

                Text("\(deadlineTasks.count) Deadlines")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.red)
            }

            if deadlineTasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("No upcoming deadlines")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                VStack(spacing: 8) {
                    ForEach(deadlineTasks.prefix(5)) { item in
                        deadlineRow(item)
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
    private func deadlineRow(_ item: DeadlineTaskItem) -> some View {
        HStack(spacing: 10) {
            Button(action: { onComplete(item.task) }) {
                Image(systemName: "circle")
                    .font(.body)
                    .foregroundStyle(badgeColor(item.urgency))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.task.displayDescription)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary)

                Text(item.task.projectTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(daysText(item))
                .font(.caption2)
                .fontWeight(.bold)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(badgeColor(item.urgency).opacity(0.15), in: Capsule())
                .foregroundStyle(badgeColor(item.urgency))
        }
        .padding(10)
        .background(Color.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func badgeColor(_ urgency: DeadlineTaskItem.Urgency) -> Color {
        switch urgency {
        case .overdue: Color.red
        case .dueThisWeek: Color.orange
        case .upcoming: Color.blue
        }
    }

    private func daysText(_ item: DeadlineTaskItem) -> String {
        if item.daysRemaining < 0 {
            return "\(abs(item.daysRemaining))d Overdue"
        } else if item.daysRemaining == 0 {
            return "Due Today"
        } else {
            return "In \(item.daysRemaining)d"
        }
    }
}
