import NextCore
import SwiftUI
import WidgetKit

struct QuickCaptureEntry: TimelineEntry {
    let date: Date
    let inboxCount: Int
    let isPlaceholder: Bool
}

struct QuickCaptureProvider: TimelineProvider {
    private let store = WidgetSnapshotStore()

    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now, inboxCount: 2, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickCaptureEntry) -> Void) {
        completion(entry(isPlaceholder: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .never))
    }

    private func entry(isPlaceholder: Bool = false) -> QuickCaptureEntry {
        let snapshot = (try? store.read()) ?? .empty
        return QuickCaptureEntry(
            date: .now,
            inboxCount: snapshot.categories.first(where: { $0.id == "general" })?.openCount ?? 0,
            isPlaceholder: isPlaceholder
        )
    }
}

struct QuickCaptureSmallView: View {
    let entry: QuickCaptureEntry
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Capture")
                    .font(.system(size: 16, weight: .bold, design: .serif))
                Spacer()
                if entry.inboxCount > 0 {
                    Text("\(entry.inboxCount)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(WidgetDesignTokens.accentTerracotta, in: Capsule())
                        .foregroundStyle(.white)
                }
            }

            Spacer()

            HStack {
                action(
                    title: "Quick Add",
                    symbol: "plus",
                    destination: WidgetDeepLink.capture.url,
                    emphasized: true
                )
                Spacer()
                action(
                    title: "AI Chat",
                    symbol: "sparkles",
                    destination: WidgetDeepLink.ai.url,
                    emphasized: false
                )
            }

            Spacer()
        }
        .foregroundStyle(WidgetDesignTokens.primaryText(for: colorScheme))
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func action(title: String, symbol: String, destination: URL, emphasized: Bool) -> some View {
        Link(destination: destination) {
            VStack(spacing: 4) {
                Circle()
                    .fill(emphasized
                        ? WidgetDesignTokens.accentTerracotta
                        : WidgetDesignTokens.pillBackground(for: colorScheme))
                    .frame(width: 38, height: 38)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(emphasized
                                ? .white
                                : WidgetDesignTokens.primaryText(for: colorScheme))
                    }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
        }
        .buttonStyle(.plain)
    }
}

struct QuickCaptureWidget: Widget {
    let kind = WidgetKind.quickCapture.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuickCaptureProvider()) { entry in
            QuickCaptureSmallView(entry: entry)
                .containerBackground(for: .widget) {
                    QuickCaptureBackground()
                }
        }
        .configurationDisplayName("Quick Capture")
        .description("Add a task or open AI Chat.")
        .supportedFamilies([.systemSmall])
    }
}

private struct QuickCaptureBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { WidgetDesignTokens.background(for: colorScheme) }
}
