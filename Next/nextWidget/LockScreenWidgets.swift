import NextCore
import SwiftUI
import WidgetKit

#if os(iOS)
private enum LockFormatters {
    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()
}

struct LockScreenEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isPlaceholder: Bool
}

struct LockScreenProvider: TimelineProvider {
    private let store = WidgetSnapshotStore()

    func placeholder(in context: Context) -> LockScreenEntry {
        LockScreenEntry(date: .now, snapshot: .placeholder(), isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LockScreenEntry) -> Void) {
        completion(LockScreenEntry(
            date: .now,
            snapshot: (try? store.read()) ?? .empty,
            isPlaceholder: context.isPreview
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LockScreenEntry>) -> Void) {
        let snapshot = (try? store.read()) ?? .empty
        let now = Date()
        let dates = [now] + snapshot.scheduleBlocks
            .filter { $0.endTime > now }
            .map { $0.endTime.addingTimeInterval(1) }
        let entries = Array(Set(dates)).sorted().prefix(8).map {
            LockScreenEntry(date: $0, snapshot: snapshot, isPlaceholder: false)
        }
        completion(Timeline(entries: Array(entries), policy: .atEnd))
    }
}

struct NextEventRectangularView: View {
    let entry: LockScreenEntry

    private var nextBlock: WidgetScheduleBlock? {
        entry.snapshot.scheduleBlocks.first {
            !$0.isComplete && $0.endTime > entry.date
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let block = nextBlock {
                Text("NEXT UP · \(LockFormatters.time.string(from: block.startTime).uppercased())")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .widgetAccentable()
                Text(block.title)
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .lineLimit(1)
                    .widgetAccentable()
            } else {
                Text("NEXT UP")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .widgetAccentable()
                Text("No events scheduled")
                    .font(.system(size: 12, weight: .medium))
                    .widgetAccentable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }
}

struct NextEventLockScreen: Widget {
    let kind = WidgetKind.nextEventLockScreen.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LockScreenProvider()) { entry in
            NextEventRectangularView(entry: entry)
        }
        .configurationDisplayName("Next Event")
        .description("Your next schedule block.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct TaskProgressCircularView: View {
    let entry: LockScreenEntry

    var body: some View {
        let stats = entry.snapshot.completionRing
        Gauge(value: Double(stats.completed), in: 0...Double(max(stats.total, 1))) {
            Image(systemName: "checkmark")
                .widgetAccentable()
        } currentValueLabel: {
            Text("\(stats.completed)/\(stats.total)")
                .font(.system(size: 11, weight: .bold))
                .widgetAccentable()
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }
}

struct TaskProgressLockScreen: Widget {
    let kind = WidgetKind.taskProgressLockScreen.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LockScreenProvider()) { entry in
            TaskProgressCircularView(entry: entry)
        }
        .configurationDisplayName("Task Progress")
        .description("Today’s task completion.")
        .supportedFamilies([.accessoryCircular])
    }
}
#endif
