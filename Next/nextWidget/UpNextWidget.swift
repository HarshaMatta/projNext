import NextCore
import SwiftUI
import WidgetKit

private enum UpNextFormatters {
    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct UpNextEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let upcoming: [WidgetScheduleBlock]
    let isPlaceholder: Bool
}

struct UpNextProvider: TimelineProvider {
    private let store = WidgetSnapshotStore()

    func placeholder(in context: Context) -> UpNextEntry {
        makeEntry(at: .now, snapshot: .placeholder(), isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) {
        let snapshot = (try? store.read()) ?? .empty
        completion(makeEntry(at: .now, snapshot: snapshot, isPlaceholder: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        let snapshot = (try? store.read()) ?? .empty
        let now = Date()
        var dates = [now]
        dates.append(contentsOf: snapshot.scheduleBlocks
            .filter { $0.endTime > now }
            .map { $0.endTime.addingTimeInterval(1) })
        let entries = Array(Set(dates))
            .sorted()
            .prefix(12)
            .map { makeEntry(at: $0, snapshot: snapshot) }
        completion(Timeline(entries: Array(entries), policy: .atEnd))
    }

    private func makeEntry(
        at date: Date,
        snapshot: WidgetSnapshot,
        isPlaceholder: Bool = false
    ) -> UpNextEntry {
        let upcoming = snapshot.scheduleBlocks
            .filter { !$0.isComplete && $0.endTime > date }
            .sorted { $0.startTime < $1.startTime }
        return UpNextEntry(
            date: date,
            snapshot: snapshot,
            upcoming: Array(upcoming.prefix(2)),
            isPlaceholder: isPlaceholder
        )
    }
}

struct UpNextMediumView: View {
    let entry: UpNextEntry
    @Environment(\.colorScheme) private var colorScheme

    private var categories: [String: WidgetCategory] {
        Dictionary(uniqueKeysWithValues: entry.snapshot.categories.map { ($0.id, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Up next")
                    .font(.system(size: 17, weight: .bold, design: .serif))
                Image(systemName: "clock")
                    .foregroundStyle(WidgetDesignTokens.accentTerracotta)
                Spacer()
            }

            if entry.upcoming.isEmpty {
                Text("No upcoming events today")
                    .font(.callout)
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(entry.upcoming) { block in
                    scheduleRow(block)
                }
            }
        }
        .foregroundStyle(WidgetDesignTokens.primaryText(for: colorScheme))
        .widgetURL(WidgetDeepLink.schedule(date: UpNextFormatters.day.string(from: entry.date)).url)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func scheduleRow(_ block: WidgetScheduleBlock) -> some View {
        HStack(spacing: 9) {
            let category = categories[block.categoryID]
            RoundedRectangle(cornerRadius: 2)
                .fill(WidgetDesignTokens.categoryColor(
                    light: category?.lightColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                    dark: category?.darkColorHex ?? WidgetDesignTokens.accentTerracottaHex,
                    scheme: colorScheme
                ))
                .frame(width: 4)
            Text(UpNextFormatters.time.string(from: block.startTime))
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(WidgetDesignTokens.pillBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 1) {
                Text(block.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(category?.name ?? "Inbox")
                    .font(.caption2)
                    .foregroundStyle(WidgetDesignTokens.mutedText(for: colorScheme))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

struct UpNextWidget: Widget {
    let kind = WidgetKind.upNext.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UpNextProvider()) { entry in
            UpNextMediumView(entry: entry)
                .containerBackground(for: .widget) {
                    UpNextBackground()
                }
        }
        .configurationDisplayName("Up Next")
        .description("Your next schedule blocks.")
        .supportedFamilies([.systemMedium])
    }
}

private struct UpNextBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { WidgetDesignTokens.background(for: colorScheme) }
}
