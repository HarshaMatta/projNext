import SwiftUI

struct NextUpWidget: View {
    let nextUpTask: TaskItem?
    let onStartFocus: (TaskItem) -> Void
    let onComplete: (TaskItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Next Up", systemImage: "bolt.fill")
                    .font(.headline)
                    .foregroundStyle(Color.orange)
                
                Spacer()

                if let priority = nextUpTask?.priority {
                    Text(priority.rawValue)
                        .font(.caption2)
                        .fontWeight(.bold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.orange)
                }
            }

            if let task = nextUpTask {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Button(action: { onComplete(task) }) {
                            Image(systemName: "circle")
                                .font(.title3)
                                .foregroundStyle(Color.orange)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.displayDescription)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.primary)
                                .lineLimit(2)

                            HStack(spacing: 8) {
                                Label(task.projectTitle, systemImage: "folder")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                if let estimate = task.estimate {
                                    Label("\(Int(estimate / 60))m", systemImage: "clock")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    
                    Button(action: { onStartFocus(task) }) {
                        Label("Start Focus", systemImage: "play.fill")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.orange, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(Color.green)
                    Text("All clear! No priority tasks pending.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 90)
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
}
