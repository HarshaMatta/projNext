import NextCore
import SwiftUI
import WidgetKit

private enum TodayFormatters {
    static let subtitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter
    }()
}

struct TodayWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isPlaceholder: Bool
}

struct TodayWidgetProvider: TimelineProvider {
    private let store = WidgetSnapshotStore()

    func placeholder(in context: Context) -> TodayWidgetEntry {
        TodayWidgetEntry(date: .now, snapshot: .placeholder(), isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) {
        completion(entry(isPlaceholder: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        let now = Date()
        let tomorrow = Calendar.current.date(
            byAdding: .day,
            value: 1,
            to: Calendar.current.startOfDay(for: now)
        ) ?? now.addingTimeInterval(86_400)
        completion(Timeline(entries: [entry(at: now)], policy: .after(tomorrow)))
    }

    private func entry(at date: Date = .now, isPlaceholder: Bool = false) -> TodayWidgetEntry {
        TodayWidgetEntry(
            date: date,
            snapshot: (try? store.read()) ?? .empty,
            isPlaceholder: isPlaceholder
        )
    }
}

struct TodaySmallView: View {
    let entry: TodayWidgetEntry
    @Environment(\.colorScheme) private var colorScheme

    private var tasks: [WidgetTask] {
        Array(entry.snapshot.todayTasks.filter { !$0.isComplete }.prefix(2))
    }

    private var categories: [String: WidgetCategory] {
        Dictionary(uniqueKeysWithValues: entry.snapshot.categories.map { ($0.id, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Today")
                    .font(.system(size: 16, weight: .bold, design: .serif))
                Text(TodayFormatters.subtitle.string(from: entry.date))
                    .font(.caption2)
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
            }

            Spacer(minLength: 2)

            if tasks.isEmpty {
                Text("No tasks for today")
                    .font(.caption)
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
            } else {
                ForEach(tasks) { task in
                    taskRow(task)
                }
            }

            Spacer(minLength: 2)

            Text("\(entry.snapshot.todayTasks.filter { !$0.isComplete }.count) open")
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(WidgetDesignTokens.pillBackground(for: colorScheme), in: Capsule())
        }
        .foregroundStyle(WidgetDesignTokens.primaryText(for: colorScheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetDeepLink.todoToday().url)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func taskRow(_ task: WidgetTask) -> some View {
        HStack(spacing: 6) {
            let category = categories[task.categoryID]
            Circle()
                .fill(WidgetDesignTokens.categoryColor(
                    light: category?.lightColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                    dark: category?.darkColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                    scheme: colorScheme
                ))
                .frame(width: 6, height: 6)
            Text(task.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
        }
    }
}

struct TodayWidget: Widget {
    let kind = WidgetKind.today.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayWidgetProvider()) { entry in
            TodaySmallView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetBackground()
                }
        }
        .configurationDisplayName("Today Tasks")
        .description("Your top tasks for today.")
        .supportedFamilies([.systemSmall])
    }
}

private struct WidgetBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        WidgetDesignTokens.background(for: colorScheme)
    }
}
