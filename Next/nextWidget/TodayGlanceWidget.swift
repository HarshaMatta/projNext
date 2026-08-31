import NextCore
import SwiftUI
import WidgetKit

struct TodayGlanceEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let isPlaceholder: Bool
}

struct TodayGlanceProvider: TimelineProvider {
    private let store = WidgetSnapshotStore()

    func placeholder(in context: Context) -> TodayGlanceEntry {
        TodayGlanceEntry(date: .now, snapshot: .placeholder(), isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayGlanceEntry) -> Void) {
        completion(TodayGlanceEntry(
            date: .now,
            snapshot: (try? store.read()) ?? .empty,
            isPlaceholder: context.isPreview
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayGlanceEntry>) -> Void) {
        let now = Date()
        let tomorrow = Calendar.current.date(
            byAdding: .day,
            value: 1,
            to: Calendar.current.startOfDay(for: now)
        ) ?? now.addingTimeInterval(86_400)
        completion(Timeline(
            entries: [TodayGlanceEntry(date: now, snapshot: (try? store.read()) ?? .empty, isPlaceholder: false)],
            policy: .after(tomorrow)
        ))
    }
}

struct TodayGlanceLargeView: View {
    let entry: TodayGlanceEntry
    @Environment(\.colorScheme) private var colorScheme

    private var totalOpen: Int {
        entry.snapshot.categories.reduce(0) { $0 + $1.openCount }
    }

    private var rows: [(WidgetCategory, WidgetTask?)] {
        entry.snapshot.categories.prefix(4).map { category in
            (category, entry.snapshot.todayTasks.first { $0.categoryID == category.id && !$0.isComplete })
        }
    }

    private var todayBlocks: [WidgetScheduleBlock] {
        entry.snapshot.scheduleBlocks.filter {
            Calendar.current.isDate($0.startTime, inSameDayAs: entry.date)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .font(.system(size: 20, weight: .bold, design: .serif))
                    Text("Category overview")
                        .font(.caption2)
                        .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
                }
                Spacer()
                Text("\(totalOpen) open")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(WidgetDesignTokens.pillBackground(for: colorScheme), in: Capsule())
            }

            Divider()

            if rows.isEmpty {
                Text("No active categories")
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
            } else {
                ForEach(rows, id: \.0.id) { category, task in
                    Link(destination: WidgetDeepLink.todoToday(categoryID: category.id).url) {
                        categoryRow(category: category, task: task)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
            scheduleStrip
        }
        .foregroundStyle(WidgetDesignTokens.primaryText(for: colorScheme))
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func categoryRow(category: WidgetCategory, task: WidgetTask?) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3)
                .fill(WidgetDesignTokens.categoryColor(
                    light: category.lightColorHex,
                    dark: category.darkColorHex,
                    scheme: colorScheme
                ))
                .frame(width: 8, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.name)
                    .font(.caption.bold())
                    .lineLimit(1)
                Text(task?.title ?? "No remaining tasks")
                    .font(.caption2)
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "circle")
                .font(.caption)
                .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
        }
    }

    private var scheduleStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Schedule")
                .font(.caption2)
                .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    if todayBlocks.isEmpty {
                        Capsule()
                            .fill(WidgetDesignTokens.pillBackground(for: colorScheme))
                    } else {
                        let spacing = CGFloat(max(todayBlocks.count - 1, 0)) * 3
                        ForEach(todayBlocks) { block in
                            let category = entry.snapshot.categories.first { $0.id == block.categoryID }
                            RoundedRectangle(cornerRadius: 2)
                                .fill(WidgetDesignTokens.categoryColor(
                                    light: category?.lightColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                                    dark: category?.darkColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                                    scheme: colorScheme
                                ))
                                .frame(width: max(2, (proxy.size.width - spacing) * block.stripFraction))
                        }
                    }
                }
            }
            .frame(height: 8)
        }
    }
}

struct TodayGlanceWidget: Widget {
    let kind = WidgetKind.todayGlance.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayGlanceProvider()) { entry in
            TodayGlanceLargeView(entry: entry)
                .containerBackground(for: .widget) {
                    TodayGlanceBackground()
                }
        }
        .configurationDisplayName("Today Glance")
        .description("Tasks and schedule by category.")
        .supportedFamilies([.systemLarge])
    }
}

private struct TodayGlanceBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { WidgetDesignTokens.background(for: colorScheme) }
}
