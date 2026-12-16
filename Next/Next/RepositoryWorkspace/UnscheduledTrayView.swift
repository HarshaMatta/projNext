import NextDomain
import SwiftUI

/// Upgraded pop-up Unscheduled staging pool used by Week (floating panel on macOS/iPad, medium/large sheet on iOS).
/// Intentionally contains zero filter pills: tasks appear in natural planning order (overdue -> due soon -> remaining -> backlog).
struct UnscheduledTrayView: View {
    let items: [UnscheduledTaskItem]
    let showProjectNames: Bool
    let isBusy: Bool
    let onPlace: (UnscheduledTaskItem) -> Void
    let onAutoPlan: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(PaperTheme.line).frame(height: 0.5)

            if items.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { item in
                            trayTile(item)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(Color.canvas)
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(alignment: .center, spacing: 7) {
                Text("Unscheduled")
                    .font(.literarySerif(19, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text("\(items.count)")
                    .font(.organicMono(11, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.surfaceMuted, in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(PaperTheme.emphasisLine, lineWidth: 0.75)
                    )
            }

            Spacer(minLength: 4)

            if !items.isEmpty {
                Button(action: onAutoPlan) {
                    Label("Auto-plan", systemImage: "sparkles")
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityIdentifier("unscheduled-auto-plan")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                    .frame(width: 28, height: 28)
                    .background(Color.surfaceMuted, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("unscheduled-close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Color.inkMuted)
            Text("Everything scheduled")
                .font(.literarySerif(16, weight: .medium))
                .foregroundStyle(Color.inkPrimary)
            Text("Open tasks with unbooked time appear here.")
                .font(.editorialSans(13))
                .foregroundStyle(Color.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func trayTile(_ item: UnscheduledTaskItem) -> some View {
        let palette = ProjectPalette(rawValue: item.project?.content.palette ?? "") ?? .slate
        let accent = PaperTheme.color(for: palette, isLight: colorScheme != .dark)

        return HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.task.content.title)
                    .font(.editorialSans(14, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if showProjectNames {
                        Text(item.project?.content.title ?? "Inbox")
                            .font(.editorialSans(11, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                    }
                    if showProjectNames && !item.metadataText.isEmpty {
                        Text("·")
                            .font(.organicMono(11))
                            .foregroundStyle(Color.inkSubtle)
                    }
                    if !item.metadataText.isEmpty {
                        Text(item.metadataText)
                            .font(.organicMono(11))
                            .foregroundStyle(item.isOverdue ? Color.warning : Color.inkMuted)
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button("Place") {
                onPlace(item)
            }
            .buttonStyle(.plain)
            .font(.editorialSans(12, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .paperSurface(fill: Color.surfaceElevated, stroke: PaperTheme.emphasisLine)
            .disabled(isBusy)
            .accessibilityIdentifier("unscheduled-place-\(item.task.id.rawValue)")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
        .draggable(item.task.id.rawValue)
        .accessibilityIdentifier("unscheduled-tile-\(item.task.id.rawValue)")
    }
}
