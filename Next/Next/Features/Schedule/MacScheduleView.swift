#if os(macOS)
import SwiftUI

// MARK: - Mac Schedule View (M3)
struct MacScheduleView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dayTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d"
        return formatter
    }()

    private static let headerDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM d, yyyy"
        return formatter
    }()

    // Layout constants from design spec (internal for test access)
    var stagingRibbonHeight: CGFloat = 88
    var hourHeight: CGFloat = 52
    var snapIntervalMinutes: Int = 15
    var activePopoverBlockID: String? = nil
    private let timeGutterWidth: CGFloat = 48
    private var snapMinutes: Int { snapIntervalMinutes }
    private let visibleHours: [Int] = Array(0...23)

    @State private var selectedSpan: ScheduleSpan = .oneDay
    @State private var centerDate: Date = Calendar.current.startOfDay(for: .now)
    @State private var editingBlock: ScheduleBlock? = nil

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var visibleDays: [ScheduleDay] {
        let count = selectedSpan.columnCount
        return (0..<count).compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .day, value: offset, to: centerDate) else { return nil }
            return ScheduleDay(title: Self.dayTitleFormatter.string(from: d), date: Self.isoDateFormatter.string(from: d))
        }
    }

    private var unstagingTasks: [TaskItem] {
        workspaceStore.cachedStagingGroups.flatMap(\.tasks)
    }

    private var totalTimelineHeight: CGFloat {
        CGFloat(visibleHours.count) * hourHeight
    }

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var darkPaper: Color { Color(red: 28/255, green: 28/255, blue: 30/255) }

    private var canvasBackground: Color {
        Color.canvas
    }

    private var headerBackground: Color {
        Color.surface
    }

    private var ribbonBackground: Color {
        Color.surfaceMuted
    }

    private func isoToday() -> String {
        Self.isoDateFormatter.string(from: today)
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Canvas Toolbar ──────────────────────────────────────────
            canvasToolbar

            // ── Staging Ribbon ──────────────────────────────────────────
            stagingRibbon

            // ── Timeline Grid ───────────────────────────────────────────
            GeometryReader { geo in
                let columnWidth = max(
                    0,
                    (geo.size.width - timeGutterWidth) / CGFloat(selectedSpan.columnCount)
                )

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        // This row owns its intrinsic height so Dynamic Type can
                        // grow without overlapping the timeline below it.
                        HStack(alignment: .bottom, spacing: 0) {
                            Color.clear
                                .frame(width: timeGutterWidth)

                            ForEach(visibleDays) { day in
                                MacScheduleDayHeader(
                                    title: day.title,
                                    isToday: day.date == isoToday()
                                )
                                .frame(width: columnWidth)
                            }
                        }

                        HStack(alignment: .top, spacing: 0) {
                            timeGutter

                            ForEach(visibleDays) { day in
                                dayTimeline(day: day, columnWidth: columnWidth)
                            }
                        }
                        .frame(height: totalTimelineHeight, alignment: .top)
                    }
                }
            }
        }
        .background(canvasBackground)
        .popover(item: $editingBlock) { block in
            MacScheduleBlockEditorPopover(
                block: block,
                workspaceStore: workspaceStore
            )
            .frame(width: 320)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macJumpToToday)) { _ in
            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                centerDate = today
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macPreviousDay)) { _ in
            shiftDays(by: -1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macNextDay)) { _ in
            shiftDays(by: 1)
        }
    }

    // MARK: - Public Interface (also used by tests)

    func dropTaskOnTimeline(taskID: String, toTime: String) {
        guard let task = workspaceStore.task(for: taskID) else { return }
        let today = {
            Self.isoDateFormatter.string(from: Calendar.current.startOfDay(for: .now))
        }()
        workspaceStore.scheduleTask(task, on: today, timeWindow: toTime)
    }

    // MARK: - Canvas Toolbar

    private var canvasToolbar: some View {
        HStack(spacing: 12) {
            // Span segment control
            Picker("Span", selection: $selectedSpan) {
                ForEach(ScheduleSpan.allCases) { span in
                    Text(span.pickerLabel).tag(span)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 120)

            Divider().frame(height: 20)

            // Day navigation
            Button(action: { shiftDays(by: -1) }) {
                Image(systemName: "chevron.left")
                    .frame(width: 24, height: 24)
                    .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)

            Button(action: { shiftDays(by: 1) }) {
                Image(systemName: "chevron.right")
                    .frame(width: 24, height: 24)
                    .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("]", modifiers: .command)

            Button("Today") {
                PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                    centerDate = today
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("t", modifiers: .command)
            .foregroundColor(.steelBlue)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine)

            Spacer()

            // Date label
            Text(headerDateLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .paperSurface(fill: headerBackground, stroke: PaperTheme.emphasisLine, shadow: true)
        .padding(12)
        .padding(.bottom, 0)
    }

    private var headerDateLabel: String {
        Self.headerDateFormatter.string(from: centerDate)
    }

    private func shiftDays(by count: Int) {
        guard let newDate = Calendar.current.date(byAdding: .day, value: count, to: centerDate) else { return }
        PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
            centerDate = newDate
        }
    }

    // MARK: - Staging Ribbon

    private var stagingRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if unstagingTasks.isEmpty {
                    Text("No unscheduled tasks")
                        .font(.system(size: 11))
                        .foregroundColor(.inkMuted)
                        .padding(.horizontal, 16)
                } else {
                    ForEach(unstagingTasks) { task in
                        MacStagingChip(task: task)
                            .draggable(task.id) {
                                MacStagingChip(task: task)
                            }
                    }
                }

                // Visual drop hint at end
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.inkMuted.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .frame(width: 90, height: 56)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 12))
                            .foregroundColor(.inkMuted.opacity(0.5))
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 16)
        }
        .frame(height: stagingRibbonHeight)
        .paperSurface(fill: ribbonBackground, stroke: PaperTheme.line, shadow: true)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    // MARK: - Time Gutter

    private var timeGutter: some View {
        VStack(spacing: 0) {
            ForEach(visibleHours, id: \.self) { hour in
                ZStack(alignment: .topTrailing) {
                    Color.clear
                    Text(hourLabel(hour))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundColor(.inkMuted)
                        .padding(.trailing, 6)
                        .offset(y: -7)
                }
                .frame(width: timeGutterWidth, height: hourHeight)
            }
        }
    }

    // MARK: - Day Timeline

    private func dayTimeline(day: ScheduleDay, columnWidth: CGFloat) -> some View {
        let isToday = day.date == isoToday()
        let blocks = workspaceStore.scheduledBlocksByDate[day.date] ?? []

        return ZStack(alignment: .topLeading) {
            // Hour grid lines
            VStack(spacing: 0) {
                ForEach(visibleHours, id: \.self) { hour in
                    VStack(spacing: 0) {
                        // Full hour line
                        Rectangle()
                            .fill(Color.black.opacity(0.06))
                            .frame(height: 0.5)
                        // Half-hour dashed line at middle
                        Spacer()
                            .frame(height: hourHeight / 2 - 0.5)
                        Rectangle()
                            .fill(Color.black.opacity(0.04))
                            .frame(height: 0.5)
                        Spacer()
                            .frame(height: hourHeight / 2 - 0.5)
                    }
                    .frame(height: hourHeight)
                }
            }

            // Today column tint
            if isToday {
                Color.steelBlue.opacity(0.04)
            }

            // Current time line
            if isToday {
                currentTimeLine
            }

            // Schedule blocks
            let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: hourHeight)
            let layouts = engine.layoutParameters(for: blocks, totalCanvasHeight: totalTimelineHeight)

            ForEach(blocks) { block in
                if let layout = layouts[block.id] {
                    let width = columnWidth * CGFloat(layout.widthFactor)
                    let x = columnWidth * CGFloat(layout.xOffsetFactor)

                    let startMin = block.interval.startHour * 60 + block.interval.startMinute
                    let blockY = CGFloat(startMin) / 60.0 * hourHeight
                    let blockH = max(CGFloat(block.interval.durationInMinutes) / 60.0 * hourHeight, hourHeight / 2)

                    MacScheduleBlockView(
                        block: block,
                        onDoubleClick: { editingBlock = block },
                        onComplete: { workspaceStore.toggleCompletion(for: block) },
                        onUnschedule: {
                            if let task = workspaceStore.task(for: block.id) {
                                workspaceStore.updateTaskScheduledDate(task, newScheduledDate: nil)
                            }
                        },
                        onDelete: { workspaceStore.deleteTask(taskID: block.id) }
                    )
                    .frame(width: width - 4, height: blockH)
                    .offset(x: x + 2, y: blockY)
                }
            }
        }
        .frame(width: columnWidth, height: totalTimelineHeight)
        .dropDestination(for: String.self) { taskIDs, location in
            guard let taskID = taskIDs.first else { return false }
            return dropStagingTask(taskID, on: day.date, at: location.y)
        }
    }

    private func dropStagingTask(_ taskID: String, on date: String, at yOffset: CGFloat) -> Bool {
        guard let task = workspaceStore.task(for: taskID) else { return false }

        let totalMinutes = Int(yOffset / hourHeight * 60)
        let snapped = (totalMinutes / snapMinutes) * snapMinutes
        let hour = min(23, max(0, snapped / 60))
        let minute = min(59, max(0, snapped % 60))
        let timeWindow = TimelineLayoutEngine.timeWindow(
            hour: hour,
            minute: minute,
            durationMinutes: 60
        )

        workspaceStore.scheduleTask(task, on: date, timeWindow: timeWindow)
        return true
    }

    // MARK: - Current Time Line

    private var currentTimeLine: some View {
        GeometryReader { _ in
            let now = Date()
            let cal = Calendar.current
            let hour = cal.component(.hour, from: now)
            let minute = cal.component(.minute, from: now)
            let yPos = CGFloat(hour * 60 + minute) / 60.0 * hourHeight

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.steelBlue)
                    .frame(height: 1)
                    .offset(y: yPos)

                Circle()
                    .fill(Color.steelBlue)
                    .frame(width: 7, height: 7)
                    .offset(x: -3.5, y: yPos - 3)
            }
        }
    }

    // MARK: - Helpers

    private func hourLabel(_ hour: Int) -> String {
        if hour == 0 { return "" }
        let suffix = hour < 12 ? "AM" : "PM"
        let h = hour == 12 ? 12 : hour % 12
        return "\(h)\(suffix)"
    }
}

// MARK: - Day Header

struct MacScheduleDayHeader: View {
    let title: String
    let isToday: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundColor(isToday ? .steelBlue : .inkSecondary)
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(isToday ? Color.steelBlue.opacity(0.06) : Color.clear)
    }
}

// MARK: - Staging Chip

struct MacStagingChip: View {
    let task: TaskItem
    @Environment(\.colorScheme) private var colorScheme

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var chipBackground: Color {
        isLightMode ? Color.linen : Color(red: 34/255, green: 34/255, blue: 32/255)
    }

    private var chipBorder: Color {
        isLightMode ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
    }

    private var chipTitleInk: Color {
        isLightMode ? Color.inkPrimary : Color.warmAlabaster
    }

    private var chipSecondaryInk: Color {
        isLightMode ? Color.inkSecondary : Color.white.opacity(0.60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.displayDescription)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(chipTitleInk)
                .lineLimit(2)

            HStack(spacing: 4) {
                Circle()
                    .fill(Color.color(for: task.palette, isLight: isLightMode))
                    .frame(width: 6, height: 6)
                Text(task.projectTitle)
                    .font(.system(size: 10))
                    .foregroundColor(chipSecondaryInk)
            }
        }
        .frame(minWidth: 90, maxWidth: 140, alignment: .leading)
        .frame(height: 56)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .paperSurface(fill: chipBackground, stroke: chipBorder, shadow: true)
    }
}

// MARK: - Mac Schedule Block View

struct MacScheduleBlockView: View {
    let block: ScheduleBlock
    let onDoubleClick: () -> Void
    let onComplete: () -> Void
    let onUnschedule: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var darkPaper: Color { Color(red: 28/255, green: 28/255, blue: 30/255) }

    private func paletteTint(for palette: ProjectPalette, isLight: Bool) -> Color {
        switch palette {
        case .matcha:
            return isLight ? Color(red: 235/255, green: 243/255, blue: 235/255) : Color(red: 114/255, green: 141/255, blue: 114/255)
        case .terracotta:
            return isLight ? Color(red: 247/255, green: 235/255, blue: 230/255) : Color(red: 160/255, green: 120/255, blue: 104/255)
        case .slate:
            return isLight ? Color(red: 235/255, green: 240/255, blue: 245/255) : Color(red: 108/255, green: 124/255, blue: 140/255)
        case .warmSand:
            return isLight ? Color(red: 247/255, green: 242/255, blue: 235/255) : Color(red: 158/255, green: 146/255, blue: 128/255)
        case .dustyRose:
            return isLight ? Color(red: 247/255, green: 235/255, blue: 238/255) : Color(red: 153/255, green: 114/255, blue: 126/255)
        case .indigoIris:
            return isLight ? Color(red: 238/255, green: 235/255, blue: 247/255) : Color(red: 110/255, green: 108/255, blue: 150/255)
        case .none:
            return isLight ? Color(red: 250/255, green: 248/255, blue: 245/255) : Color.white.opacity(0.12)
        }
    }

    private var cardFillColor: Color {
        isLightMode ? paletteTint(for: block.palette, isLight: true) : darkPaper
    }

    private var cardTintColor: Color {
        paletteTint(for: block.palette, isLight: false)
    }

    private var cardBorderColor: Color {
        isLightMode ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
    }

    private var titleInk: Color {
        isLightMode ? Color.inkPrimary : Color.warmAlabaster
    }

    private var secondaryInk: Color {
        isLightMode ? Color.inkSecondary : Color.white.opacity(0.60)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Card background
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFillColor.opacity(block.isCompleted ? 0.5 : 1.0))
            if !isLightMode {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cardTintColor.opacity(0.14))
            }
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isHovered ? PaperTheme.emphasisLine : cardBorderColor, lineWidth: isHovered ? 1 : 0.5)

            ViewThatFits(in: .vertical) {
                blockLabels(showsTimeRange: true, titleLineLimit: 2)
                blockLabels(showsTimeRange: false, titleLineLimit: 2)
                blockLabels(showsTimeRange: false, titleLineLimit: 1)
            }
            .padding(5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Hover: edit badge
            if isHovered {
                Button(action: onDoubleClick) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .padding(3)
                        .background(isLightMode ? Color.black.opacity(0.08) : Color.white.opacity(0.10))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(4)
            }
        }
        .shadow(color: PaperTheme.shadow.opacity(isHovered ? 1 : 0.55), radius: isHovered ? 3 : 2, x: 0, y: 1)
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { onDoubleClick() }
        .contextMenu {
            Button("Edit") { onDoubleClick() }
            Button(block.isCompleted ? "Mark Incomplete" : "Mark Complete") { onComplete() }
            Button("Unschedule") { onUnschedule() }
            Divider()
            Button("Delete", role: .destructive) { onDelete() }
        }
    }

    private func blockLabels(showsTimeRange: Bool, titleLineLimit: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(block.title)
                .font(.caption2.weight(.medium))
                .foregroundColor(titleInk)
                .strikethrough(block.isCompleted)
                .opacity(block.isCompleted ? 0.5 : 1.0)
                .lineLimit(titleLineLimit)
                .minimumScaleFactor(0.85)

            if showsTimeRange {
                Text(timeRangeLabel)
                    .font(.caption2)
                    .foregroundColor(secondaryInk)
                    .opacity(block.isCompleted ? 0.5 : 1.0)
            }
        }
    }

    private var timeRangeLabel: String {
        let sh = block.interval.startHour
        let sm = block.interval.startMinute
        let dur = block.interval.durationInMinutes
        let eh = (sh * 60 + sm + dur) / 60
        let em = (sh * 60 + sm + dur) % 60
        return "\(formatTime(sh, sm))–\(formatTime(eh, em))"
    }

    private func formatTime(_ hour: Int, _ minute: Int) -> String {
        let suffix = hour < 12 ? "am" : "pm"
        let h = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return minute == 0 ? "\(h)\(suffix)" : "\(h):\(String(format: "%02d", minute))\(suffix)"
    }
}

// MARK: - Schedule Block Editor Popover

struct MacScheduleBlockEditorPopover: View {
    let block: ScheduleBlock
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var startHour: Int = 9
    @State private var startMinute: Int = 0
    @State private var durationMinutes: Int = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Block")
                .font(.headline)

            TextField("Task title", text: $title)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text("Start")
                Stepper("\(formatTime(startHour, startMinute))", value: $startHour, in: 0...23)
                Stepper(":\(String(format: "%02d", startMinute))", value: $startMinute, in: 0...45, step: 15)
            }

            HStack {
                Text("Duration")
                Stepper("\(durationMinutes) min", value: $durationMinutes, in: 15...480, step: 15)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                Spacer()
                Button("Save") {
                    let endTotalMins = startHour * 60 + startMinute + durationMinutes
                    let newInterval = TimeIntervalBlock(
                        startHour: startHour,
                        startMinute: startMinute,
                        endHour: min(23, endTotalMins / 60),
                        endMinute: endTotalMins % 60
                    )
                    workspaceStore.updateTaskInterval(for: block, to: newInterval)
                    if !title.isEmpty && title != block.title {
                        if let task = workspaceStore.task(for: block.id) {
                            workspaceStore.updateTaskDescription(task, newDescription: title)
                        }
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .onAppear {
            title = block.title
            startHour = block.interval.startHour
            startMinute = block.interval.startMinute
            durationMinutes = block.interval.durationInMinutes
        }
    }

    private func formatTime(_ hour: Int, _ minute: Int) -> String {
        let suffix = hour < 12 ? "AM" : "PM"
        let h = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return "\(h):\(String(format: "%02d", minute)) \(suffix)"
    }
}

// MARK: - Helpers

private extension TaskItem {
    var palette: ProjectPalette {
        ProjectAccentCatalog.shared.palette(for: projectTitle)
    }
}

private extension TimelineLayoutEngine {
    static func timeWindow(hour: Int, minute: Int, durationMinutes: Int) -> String {
        let endTotalMins = hour * 60 + minute + durationMinutes
        let endHour = min(23, endTotalMins / 60)
        let endMin = endTotalMins % 60
        return "\(String(format: "%02d", hour)):\(String(format: "%02d", minute))-\(String(format: "%02d", endHour)):\(String(format: "%02d", endMin))"
    }
}
#endif
