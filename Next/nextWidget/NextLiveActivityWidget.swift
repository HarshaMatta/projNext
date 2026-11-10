import SwiftUI
import WidgetKit
/// Experimental / Preview: Dynamic Island / Live Activity widget.
/// Excluded from production NextWidgetBundle; Live Activities require active foreground session management.
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

struct NextLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NextActivityAttributes.self) { context in
            // Lock Screen / notification banner UI
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.taskTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.state.projectTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(timerInterval: Date()...context.state.endDate, countsDown: true)
                    .font(.title2.monospacedDigit().bold())
                    .foregroundStyle(.blue)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.state.taskTitle)
                                .font(.subheadline)
                                .lineLimit(1)
                            Label(context.state.projectTitle, systemImage: "folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(timerInterval: Date()...context.state.endDate, countsDown: true)
                            .font(.title3.monospacedDigit().bold())
                    }
                }
            } compactLeading: {
                Image(systemName: "checkmark.circle")
            } compactTrailing: {
                Text(timerInterval: Date()...context.state.endDate, countsDown: true)
                    .font(.caption.monospacedDigit())
            } minimal: {
                Image(systemName: "checkmark.circle")
            }
        }
    }
}
#endif
