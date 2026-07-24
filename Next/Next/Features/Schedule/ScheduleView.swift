import SwiftUI

struct ScheduleView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @Binding var scheduleSpan: ScheduleSpan
    @Binding var isSheetPresented: Bool
    @Binding var sheetDetent: BottomSheetDetent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var walkthroughController: WalkthroughController

    private let horizontalEdgeBuffer: CGFloat = 6
    private let topPadding: CGFloat = 10

    private let days = ScheduleDay.upcoming()
    private let hourSectors = Array(9...17)

    private var visibleDays: [ScheduleDay] {
        Array(days.prefix(scheduleSpan.columnCount))
    }

    var body: some View {
        GeometryReader { geometry in
            let availableHeight = max(geometry.size.height, 0)
            let bottomSheetPadding = isSheetPresented ? sheetDetent.height(for: availableHeight) : 0
            let collapsedGridMinimumHeight = max(
                availableHeight - topPadding - BottomSheetDetent.superExpandedHeight(for: availableHeight) - 24,
                availableHeight * 0.35
            )

            WorkspaceScreenShell(
                spacing: 6,
                horizontalPadding: horizontalEdgeBuffer,
                topPadding: topPadding,
                bottomPadding: 10
            ) {
                HStack(alignment: .center) {
                    Text("Schedule")
                        .font(.literarySerif(34, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)

                    Spacer()

                    PaperIconButton(
                        systemName: "tray.full",
                        fill: .surfaceMuted,
                        symbolColor: .inkPrimary,
                        accessibilityLabel: isSheetPresented ? "Collapse staging pool" : "Open staging pool"
                    ) {
                        toggleSheetDetent()
                    }

                    AppearanceSettingsButton()
                }
                .frame(height: 40, alignment: .center)
                .padding(.bottom, 1)

                ScheduleSpanPicker(selection: $scheduleSpan)
                    .padding(.bottom, 1)

                ScheduleTimelineGrid(
                    days: visibleDays,
                    hourSectors: hourSectors,
                    columnCount: scheduleSpan.columnCount,
                    screenWidth: geometry.size.width,
                    minimumHeight: collapsedGridMinimumHeight,
                    scheduledBlocksForDate: { date in workspaceStore.scheduledBlocksByDate[date] ?? [] },
                    taskForID: { id in workspaceStore.task(for: id) },
                    toggleCompletion: { block in workspaceStore.toggleCompletion(for: block) },
                    updateTaskInterval: { block, interval in workspaceStore.updateTaskInterval(for: block, to: interval) },
                    executeTimelineDrop: { task, date, window in executeTimelineDrop(for: task, destinationDate: date, destinationTimeWindow: window) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.bottom, bottomSheetPadding)
                .coordinateSpace(name: "TimelineCanvas")
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private func executeTimelineDrop(for task: TaskItem, destinationDate: String, destinationTimeWindow: String) {
        workspaceStore.scheduleTask(task, on: destinationDate, timeWindow: destinationTimeWindow)
        walkthroughController.complete(.schedule)
    }

    private func toggleSheetDetent() {
        PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
            if isSheetPresented {
                isSheetPresented = false
                sheetDetent = .collapsed
            } else {
                isSheetPresented = true
                sheetDetent = .expanded
            }
        }
    }
}

private struct ScheduleSpanPicker: View {
    @Binding var selection: ScheduleSpan
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ScheduleSpan.allCases) { span in
                Button {
                    PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                        selection = span
                    }
                } label: {
                    ZStack {
                        if selection == span {
                            Circle()
                                .fill(Color.selectionAccent)
                                .frame(width: 22, height: 22)
                                .transition(.scale.combined(with: .opacity))
                        }

                        Text(span.pickerLabel)
                            .font(.editorialSans(11, weight: .bold))
                            .foregroundStyle(Color.inkPrimary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 120, height: 28)
        .background(
            Capsule(style: .continuous)
                .fill(Color.surfaceMuted)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(PaperTheme.emphasisLine, lineWidth: 0.5)
        )
    }
}
