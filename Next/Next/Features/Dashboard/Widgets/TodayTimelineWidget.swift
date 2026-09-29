import SwiftUI

struct TodayTimelineWidget: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    
    private static let hourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "ha"
        return f
    }()

    private static let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var todayString: String {
        Self.todayFormatter.string(from: Date())
    }

    private var scheduledTodayBlocks: [ScheduleBlock] {
        workspaceStore.scheduledBlocksByDate[todayString] ?? []
    }

    private var currentHour: Int {
        Calendar.current.component(.hour, from: Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Today's Timeline", systemImage: "calendar.day.timeline.left")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .layoutPriority(1)
                
                Spacer()

                Text("\(scheduledTodayBlocks.count) Scheduled")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }

            if scheduledTodayBlocks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("No time blocks scheduled today")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(Color.surfaceMuted.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(scheduledTodayBlocks.sorted(by: { $0.interval.startHour < $1.interval.startHour })) { block in
                            timelineBlockRow(block)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 260)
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
    private func timelineBlockRow(_ block: ScheduleBlock) -> some View {
        let isCurrent = block.interval.startHour <= currentHour && currentHour < block.interval.endHour
        
        HStack(spacing: 12) {
            Text(timeWindowText(block.interval))
                .font(.caption2)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                .frame(width: 80, alignment: .leading)

            Rectangle()
                .fill(isCurrent ? Color.accentColor : Color.line)
                .frame(width: 3)
                .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 2) {
                Text(block.title)
                    .font(.subheadline)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .strikethrough(block.isCompleted)
                    .foregroundStyle(block.isCompleted ? .secondary : .primary)
                
                Text("\(block.interval.durationInMinutes) mins")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if block.isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
            } else if isCurrent {
                Text("NOW")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .padding(10)
        .background(isCurrent ? Color.accentColor.opacity(0.08) : Color.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func timeWindowText(_ interval: TimeIntervalBlock) -> String {
        String(format: "%02d:%02d–%02d:%02d", interval.startHour, interval.startMinute, interval.endHour, interval.endMinute)
    }
}
