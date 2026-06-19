import Combine
import SwiftUI

struct ScheduleTimelineGrid: View {
    // MARK: - Static cached formatters (BUG-19)
    private static let isoDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        return f
    }()
    private static let dayNameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()
    private static let dateNumberFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d"
        return f
    }()
    let days: [ScheduleDay]
    let hourSectors: [Int]
    let columnCount: Int
    let screenWidth: CGFloat
    let minimumHeight: CGFloat
    let scheduledBlocksForDate: (String) -> [ScheduleBlock]
    let taskForID: (String) -> TaskItem?
    let toggleCompletion: (ScheduleBlock) -> Void
    let updateTaskInterval: (ScheduleBlock, TimeIntervalBlock) -> Void
    let executeTimelineDrop: (TaskItem, String, String) -> Void

    @State private var nowYOffset: CGFloat = 0
    @State private var todayDateString: String = ""
    @State private var hasScrolledToCurrentTime = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeEditBlockID: String? = nil
    @State private var blockEditState: BlockEditState = .idle
    @State private var showEditSheet = false
    @State private var selectedBlock: ScheduleBlock? = nil

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var dayColumnWidth: CGFloat {
        ScheduleTimelineLayoutMetrics.dayColumnWidth(screenWidth: screenWidth, columnCount: columnCount)
    }

    private var totalCanvasHeight: CGFloat {
        24.0 * ScheduleTimelineLayoutMetrics.rowHeight
    }

    private var charcoalWalnut: Color {
        Color(red: 44/255, green: 40/255, blue: 37/255)
    }
    private var darkPaper: Color { Color(red: 28/255, green: 28/255, blue: 30/255) }

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var canvasFillColor: Color {
        isLightMode ? Color.surfaceMuted : darkPaper
    }

    private var headerPrimaryInk: Color {
        isLightMode ? Color.inkPrimary : Color.warmAlabaster
    }

    private var headerSecondaryInk: Color {
        isLightMode ? Color.inkSecondary : Color.white.opacity(0.62)
    }

    private var rulerLabelInk: Color {
        isLightMode ? Color.inkPrimary.opacity(0.40) : Color.white.opacity(0.54)
    }

    private var gridLineColor: Color {
        isLightMode ? charcoalWalnut.opacity(0.12) : Color.white.opacity(0.08)
    }

    private var columnBorderColor: Color {
        isLightMode ? PaperTheme.line.opacity(0.12) : Color.white.opacity(0.10)
    }

    private var todayBadgeTextColor: Color {
        isLightMode ? .white : Color.warmAlabaster
    }

    private func updateNowIndicator() {
        let now = Date()
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let totalMinutes = CGFloat(hour * 60 + minute)
        self.nowYOffset = (totalMinutes / 1440.0) * totalCanvasHeight
        
        // BUG-20: Use static formatter; only assign if date actually changed to avoid spurious re-renders
        let newDateString = Self.isoDateFormatter.string(from: now)
        if newDateString != todayDateString {
            todayDateString = newDateString
        }
    }

    var body: some View {
        let colWidth = dayColumnWidth
        let canvasHeight = totalCanvasHeight

        VStack(alignment: .leading, spacing: 0) {
            // Date header row — fixed, never moves
            HStack(spacing: 12) {
                Spacer()
                    .frame(width: 45) // TimeRulerAxisColumn width (45pt)
                
                ForEach(days) { day in
                    VStack(alignment: .center, spacing: 2) {
                        // Day name (e.g. "Mon") — 11px, secondary/muted text color
                        Text(parseDayName(from: day.date))
                            .font(.editorialSans(11, weight: .medium))
                            .foregroundColor(headerSecondaryInk)
                        
                        // Date number (e.g. "15") below it — 14px, primary text color
                        if day.date == todayDateString {
                            Text(parseDateNumber(from: day.date))
                                .font(.editorialSans(14, weight: .bold))
                                .foregroundColor(todayBadgeTextColor)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.accentPill))
                        } else {
                            Text(parseDateNumber(from: day.date))
                                .font(.editorialSans(14, weight: .semibold))
                                .foregroundColor(headerPrimaryInk)
                                .frame(height: 24)
                        }
                    }
                    .frame(width: colWidth, height: ScheduleTimelineLayoutMetrics.dayHeaderHeight, alignment: .center)
                }
            }
            .padding(.horizontal, ScheduleTimelineLayoutMetrics.panelPadding)
            .padding(.bottom, 6)
            .background(canvasFillColor)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(gridLineColor)
                    .frame(height: 0.5)
            }
            
            // VerticalScrollView — only scrolls vertically
            ScrollViewReader { verticalProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 12) {
                        // TimeRulerAxisColumn (Width: 45pt, anchors hours 00:00 to 24:00 vertically via single ticks)
                        ZStack(alignment: .topLeading) {
                            ForEach(0...24, id: \.self) { hour in
                                let y = CGFloat(hour) * ScheduleTimelineLayoutMetrics.rowHeight
                                Text(String(format: "%02d:00", hour))
                                    .font(.organicMono(11, weight: .medium))
                                    .foregroundStyle(rulerLabelInk)
                                    .frame(width: 45, alignment: .trailing)
                                    .position(x: 45 / 2.0, y: y)
                                    .id(hour)
                            }
                        }
                        .frame(width: 45, height: canvasHeight)
                        
                        // Day columns ForEach
                        ForEach(days) { day in
                            let blocks = scheduledBlocksForDate(day.date)
                            let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: ScheduleTimelineLayoutMetrics.rowHeight)
                            let layouts = engine.layoutParameters(for: blocks, totalCanvasHeight: canvasHeight)
                            
                            // DayCanvasColumnSheet (ZStack, alignment: .topLeading)
                            return ZStack(alignment: .topLeading) {
                                // Background Hour Ruler Line Accents (Charcoal Walnut ink color at 12% opacity stretched full width)
                                ZStack(alignment: .topLeading) {
                                    ForEach(0...24, id: \.self) { hour in
                                        let y = CGFloat(hour) * ScheduleTimelineLayoutMetrics.rowHeight
                                        Rectangle()
                                            .fill(gridLineColor)
                                            .frame(height: 0.5)
                                            .offset(y: y)
                                    }
                                }
                                .drawingGroup()
                                
                                // Foreground Task Card Layers
                                ForEach(blocks) { block in
                                    if let layout = layouts[block.id] {
                                        let width = colWidth * CGFloat(layout.widthFactor)
                                        let x = colWidth * CGFloat(layout.xOffsetFactor)
                                        let groupName = taskForID(block.id)?.projectTitle ?? "General"
                                        let isTarget = block.id == activeEditBlockID
                                        
                                        ScheduleBlockView(
                                            block: block,
                                            groupName: groupName,
                                            width: width,
                                            colWidth: colWidth,
                                            onToggleCompletion: {
                                                toggleCompletion(block)
                                            },
                                            onLongPress: {
                                                activeEditBlockID = block.id
                                                blockEditState = .lifted
                                            },
                                            isEditing: isTarget,
                                            editState: isTarget ? blockEditState : .idle,
                                            onDragEnded: { newStartMinute in
                                                persistDragUpdate(block: block, newStartMinute: newStartMinute)
                                            },
                                            onResizeEnded: { newDurationMinutes in
                                                persistResizeUpdate(block: block, newDurationMinutes: newDurationMinutes)
                                            }
                                        )
                                        .id(block.id)
                                        .frame(width: width)
                                        .offset(x: x, y: layout.yOffset)
                                        .highPriorityGesture(
                                            TapGesture(count: 2)
                                                .onEnded {
                                                    selectedBlock = block
                                                    showEditSheet = true
                                                }
                                        )
                                        .opacity(activeEditBlockID != nil && !isTarget ? 0.40 : 1.0)
                                        .blur(radius: activeEditBlockID != nil && !isTarget ? 1.0 : 0.0)
                                        .compositingGroup()
                                        .animation(.easeInOut(duration: 0.2), value: activeEditBlockID)
                                    }
                                }
                                
                                // Real-time "now" indicator (only on today's column)
                                if day.date == todayDateString {
                                    Path { path in
                                        path.move(to: CGPoint(x: 0, y: nowYOffset))
                                        path.addLine(to: CGPoint(x: colWidth, y: nowYOffset))
                                    }
                                    .stroke(Color.accentPill, lineWidth: 2)
                                    
                                    Circle()
                                        .fill(Color.accentPill)
                                        .frame(width: 7, height: 7)
                                        .position(x: 0, y: nowYOffset)
                                }
                            }
                            .frame(width: colWidth, height: canvasHeight)
                            .background(canvasFillColor)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(columnBorderColor, lineWidth: 0.5)
                            )
                            .cornerRadius(8)
                            .contentShape(Rectangle())
                            .coordinateSpace(name: "TimelineCanvas")
                            .dropDestination(for: String.self) { items, location in
                                guard
                                    let idString = items.first,
                                    let task = taskForID(idString)
                                else {
                                    return false
                                }
                                
                                if let resolution = engine.resolveDrop(yOffset: location.y, totalCanvasHeight: canvasHeight) {
                                    executeTimelineDrop(task, day.date, resolution.timeWindow)
                                    return true
                                }
                                return false
                            }
                        }
                    }
                    .padding(.horizontal, ScheduleTimelineLayoutMetrics.panelPadding)
                }
                .onAppear {
                    updateNowIndicator()
                    if !hasScrolledToCurrentTime {
                        let currentHour = Calendar.current.component(.hour, from: Date())
                        let targetHour = max(0, currentHour - 1)
                        verticalProxy.scrollTo(targetHour, anchor: .top)
                        hasScrolledToCurrentTime = true
                    }
                }
                .onReceive(timer) { _ in
                    updateNowIndicator()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minHeight: minimumHeight, maxHeight: .infinity, alignment: .topLeading)
        .paperSurface(fill: canvasFillColor, stroke: columnBorderColor, shadow: true)
        .sheet(isPresented: $showEditSheet) {
            if let selectedBlock = selectedBlock {
                EditScheduleItemView(block: selectedBlock, task: taskForID(selectedBlock.id))
                    .presentationDetents([.height(380)])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(24)
                    .presentationBackground(Color(red: 250/255, green: 248/255, blue: 245/255))
            }
        }
    }

    private func persistDragUpdate(block: ScheduleBlock, newStartMinute: Int) {
        // BUG-07: Inline trivial string formatting on main thread — no async needed
        let duration = block.interval.durationInMinutes
        let endMinutes = min(newStartMinute + duration, 24 * 60)
        let newTimeWindow = String(
            format: "%02d:%02d-%02d:%02d",
            newStartMinute / 60, newStartMinute % 60,
            endMinutes / 60, endMinutes % 60
        )
        let newInterval = TimeIntervalBlock(rawValue: newTimeWindow)
        updateTaskInterval(block, newInterval)
        // BUG-09: Only clear edit state if this block is still the active one
        if activeEditBlockID == block.id {
            activeEditBlockID = nil
            blockEditState = .idle
        }
    }

    private func persistResizeUpdate(block: ScheduleBlock, newDurationMinutes: Int) {
        // BUG-07: Inline trivial string formatting on main thread — no async needed
        let startMinutes = (block.interval.startHour * 60) + block.interval.startMinute
        let endMinutes = min(startMinutes + newDurationMinutes, 24 * 60)
        let newTimeWindow = String(
            format: "%02d:%02d-%02d:%02d",
            block.interval.startHour, block.interval.startMinute,
            endMinutes / 60, endMinutes % 60
        )
        let newInterval = TimeIntervalBlock(rawValue: newTimeWindow)
        updateTaskInterval(block, newInterval)
        // BUG-09: Only clear edit state if this block is still the active one
        if activeEditBlockID == block.id {
            activeEditBlockID = nil
            blockEditState = .idle
        }
    }

    private func parseDayName(from dateString: String) -> String {
        // BUG-19: Use static cached formatters
        guard let date = Self.isoDateFormatter.date(from: dateString) else { return "" }
        return Self.dayNameFormatter.string(from: date)
    }

    private func parseDateNumber(from dateString: String) -> String {
        // BUG-19: Use static cached formatters
        guard let date = Self.isoDateFormatter.date(from: dateString) else { return "" }
        return Self.dateNumberFormatter.string(from: date)
    }
}
