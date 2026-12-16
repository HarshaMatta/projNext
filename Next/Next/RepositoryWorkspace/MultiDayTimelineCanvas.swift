import NextDomain
import SwiftUI

/// Deterministic vertical coordinate math for `MultiDayTimelineCanvas`.
struct ScheduleLayoutMetrics: Equatable, Sendable {
    let hourHeight: CGFloat
    let timeGutterWidth: CGFloat
    let snapIntervalMinutes: Int
    let startHour: Int
    let endHour: Int

    init(
        hourHeight: CGFloat = 60,
        timeGutterWidth: CGFloat = 52,
        snapIntervalMinutes: Int = 15,
        startHour: Int = 0,
        endHour: Int = 24
    ) {
        self.hourHeight = max(24, hourHeight)
        self.timeGutterWidth = max(36, timeGutterWidth)
        self.snapIntervalMinutes = max(5, snapIntervalMinutes)
        self.startHour = max(0, startHour)
        self.endHour = min(24, max(startHour + 1, endHour))
    }

    var totalHours: Int { endHour - startHour }
    var totalHeight: CGFloat { CGFloat(totalHours) * hourHeight }

    func yOffset(for instant: Date, on day: PlanningDay) -> CGFloat {
        let clamped = min(max(instant, day.interval.start), day.interval.end)
        let seconds = clamped.timeIntervalSince(day.interval.start)
        let hours = seconds / 3600.0
        let raw = CGFloat(hours - Double(startHour)) * hourHeight
        guard raw.isFinite else { return 0 }
        return min(max(raw, 0), totalHeight)
    }

    func height(start: Date, end: Date, on day: PlanningDay) -> CGFloat {
        let clippedStart = max(start, day.interval.start)
        let clippedEnd = min(end, day.interval.end)
        guard clippedEnd > clippedStart else { return 0 }
        let top = yOffset(for: clippedStart, on: day)
        let bottom = yOffset(for: clippedEnd, on: day)
        let computed = max(15, bottom - top)
        return computed.isFinite ? computed : 15
    }

    func snappedMinute(forY y: CGFloat) -> Int {
        guard y.isFinite else { return startHour * 60 }
        let clampedY = min(max(y, 0), totalHeight)
        let rawMinutes = (Double(clampedY / hourHeight) + Double(startHour)) * 60.0
        let step = Double(snapIntervalMinutes)
        let snapped = Int((rawMinutes / step).rounded()) * snapIntervalMinutes
        return min(max(snapped, startHour * 60), endHour * 60 - snapIntervalMinutes)
    }

    func snappedDeltaMinutes(forTranslationY dy: CGFloat) -> Int {
        guard dy.isFinite else { return 0 }
        let rawMinutes = Double(dy / hourHeight) * 60.0
        let step = Double(snapIntervalMinutes)
        return Int((rawMinutes / step).rounded()) * snapIntervalMinutes
    }
}

/// Computes non-overlapping horizontal lanes for sessions clipped to one `PlanningDay`.
struct TimelineColumnSessionLayout {
    struct Block: Identifiable {
        let session: SessionProjection
        let start: Date
        let end: Date
        let lane: Int
        let totalLanes: Int
        let clippedStart: Bool
        let clippedEnd: Bool
        var id: DomainID { session.id }
    }

    let blocks: [Block]

    init(day: PlanningDay, sessions: [SessionProjection]) {
        let visible = sessions.compactMap { session -> (SessionProjection, Date, Date)? in
            guard case let .resolved(start, end, _) = session.timing,
                  start.date < end.date,
                  day.overlaps(session.timing) else { return nil }
            return (session, start.date, end.date)
        }.sorted {
            if $0.1 == $1.1 { return $0.0.id < $1.0.id }
            return $0.1 < $1.1
        }

        var laneEnds: [Date] = []
        var placed: [(SessionProjection, Date, Date, Int, Bool, Bool)] = []
        for (session, rawStart, rawEnd) in visible {
            let start = max(rawStart, day.interval.start)
            let end = min(rawEnd, day.interval.end)
            let lane = laneEnds.firstIndex(where: { $0 <= start }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(end) } else { laneEnds[lane] = end }
            placed.append((session, start, end, lane, start > rawStart, end < rawEnd))
        }

        let laneCount = max(laneEnds.count, 1)
        blocks = placed.map { session, start, end, lane, clippedStart, clippedEnd in
            Block(
                session: session,
                start: start,
                end: end,
                lane: lane,
                totalLanes: laneCount,
                clippedStart: clippedStart,
                clippedEnd: clippedEnd
            )
        }
    }
}

/// Shared midnight-to-midnight vertical multi-day timeline used by Today, Week, and Project Schedule.
struct MultiDayTimelineCanvas: View {
    let days: [PlanningDay]
    let tasksByID: [DomainID: TaskProjection]
    let projectsByID: [DomainID: ProjectProjection]
    let sessions: [SessionProjection]
    let overlappingSessionIDs: Set<DomainID>
    let externalEvents: [ExternalCalendarEvent]
    let previewBlocks: [MakeTimePreviewBlock]
    let dimmedProjectFilter: DomainID?
    var workingHoursStartMinute: Int = 9 * 60
    var scrollResetID: UUID = UUID()
    let canEditSession: (SessionProjection) -> Bool
    let metrics: ScheduleLayoutMetrics

    var onTapEmptySlot: ((PlanningDay, Int) -> Void)? = nil
    var onDropTask: ((String, PlanningDay, Int) -> Bool)? = nil
    var onMoveSession: ((SessionProjection, Date, Date) -> Void)? = nil
    var onResizeSession: ((SessionProjection, Date) -> Void)? = nil
    var onToggleTaskCompletion: ((TaskProjection) -> Void)? = nil
    var onEditSessionDetails: ((SessionProjection) -> Void)? = nil
    var onReplanSession: ((SessionProjection) -> Void)? = nil
    var onDeleteSession: ((SessionProjection) -> Void)? = nil
    var onAcceptPreviews: (() -> Void)? = nil
    var onDiscardPreviews: (() -> Void)? = nil

    @Environment(\.timeZone) private var zone
    @Environment(\.colorScheme) private var colorScheme
    @State private var inspectedSession: SessionProjection?
    @State private var dragTargetColumnX: CGFloat = 0

    private var todayDate: DateOnly? {
        try? PlanningDay(containing: Date(), timeZone: zone).date
    }

    private func computedColumnWidth(totalGridColumnsWidth: CGFloat) -> CGFloat {
        let count = CGFloat(max(days.count, 1))
        let computed = totalGridColumnsWidth / count
        return computed.isFinite && computed > 48 ? computed : 120
    }

    private var initialScrollHour: Int {
        Self.anchorHour(workingHoursStartMinute: workingHoursStartMinute, days: days, sessions: sessions, zone: zone)
    }

    static func anchorHour(
        workingHoursStartMinute: Int,
        days: [PlanningDay],
        sessions: [SessionProjection],
        zone: TimeZone
    ) -> Int {
        let workStartHour = max(0, min(23, (workingHoursStartMinute / 60) - 1))
        let dayIDs = Set(days.map(\.date))
        let firstDaytimeHour = sessions.compactMap { session -> Int? in
            guard case let .resolved(start, _, _) = session.timing,
                  let day = try? PlanningDay(containing: start.date, timeZone: zone),
                  dayIDs.contains(day.date) else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            let hour = cal.component(.hour, from: start.date)
            return hour >= 6 ? hour : nil
        }.min()
        if let firstDaytimeHour {
            return max(0, min(workStartHour, firstDaytimeHour - 1))
        }
        return workStartHour
    }

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                if days.count > 1 {
                    dayHeaderStrip
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        HStack(alignment: .top, spacing: 0) {
                            timeGutter
                            dayColumnsGrid
                        }
                        .frame(height: metrics.totalHeight, alignment: .topLeading)
                        .coordinateSpace(name: "NextTimelineGrid")
                    }
                    .onAppear {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            proxy.scrollTo("timeline-hour-\(initialScrollHour)", anchor: .top)
                        }
                    }
                    .task(id: scrollResetID) {
                        let target = initialScrollHour
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            proxy.scrollTo("timeline-hour-\(target)", anchor: .top)
                        }
                    }
                }
            }
            .paperCardStyle()

            if !previewBlocks.isEmpty {
                previewConfirmationBar
            }
        }
        #if os(iOS)
        .sheet(item: $inspectedSession) { session in
            sessionInspectorContent(for: session)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        #endif
    }

    // MARK: - Day Headers

    private var dayHeaderStrip: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: metrics.timeGutterWidth, height: 38)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(PaperTheme.line).frame(width: 0.5)
                }

            ForEach(days, id: \.date) { day in
                let isToday = day.date == todayDate
                let dayBookedHours = bookedHours(on: day)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.interval.start.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).day()))
                        .font(.editorialSans(12, weight: isToday ? .bold : .semibold))
                        .foregroundStyle(isToday ? Color.warning : Color.inkPrimary)

                    Spacer(minLength: 2)

                    if dayBookedHours > 0 {
                        Text(formatHours(dayBookedHours))
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(Color.inkMuted)
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
                .overlay(alignment: .leading) {
                    Rectangle().fill(PaperTheme.line).frame(width: 0.5)
                }
            }
        }
        .background(Color.surfaceMuted)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PaperTheme.line).frame(height: 0.5)
        }
    }

    // MARK: - Time Gutter

    private var timeGutter: some View {
        VStack(spacing: 0) {
            ForEach(metrics.startHour..<metrics.endHour, id: \.self) { hour in
                ZStack(alignment: .topTrailing) {
                    Color.clear
                    if hour > 0 {
                        Text(hourLabel(hour))
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(Color.inkMuted)
                            .padding(.trailing, 8)
                            .offset(y: -6)
                    }
                }
                .frame(width: metrics.timeGutterWidth, height: metrics.hourHeight)
                .id("timeline-hour-\(hour)")
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(PaperTheme.line).frame(width: 0.5)
        }
    }

    // MARK: - Columns

    private var dayColumnsGrid: some View {
        GeometryReader { geo in
            let colWidth = computedColumnWidth(totalGridColumnsWidth: geo.size.width)
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                    dayColumn(day, index: index, columnWidth: colWidth)
                }
            }
        }
        .frame(height: metrics.totalHeight)
    }

    private func dayColumn(_ day: PlanningDay, index: Int, columnWidth: CGFloat) -> some View {
        let daySessions = sessions.filter { day.overlaps($0.timing) }
        let layout = TimelineColumnSessionLayout(day: day, sessions: daySessions)
        let dayEvents = externalEvents.filter { $0.end > day.interval.start && $0.start < day.interval.end }
        let dayPreviews = previewBlocks.filter { $0.end > day.interval.start && $0.start < day.interval.end }
        let isToday = day.date == todayDate

        return ZStack(alignment: .topLeading) {
            // Layer 1: Hour gridlines + tap-to-schedule slot targets
            VStack(spacing: 0) {
                ForEach(metrics.startHour..<metrics.endHour, id: \.self) { hour in
                    Rectangle()
                        .fill(Color.clear)
                        .frame(height: metrics.hourHeight)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onTapEmptySlot?(day, hour * 60)
                        }
                        .overlay(alignment: .top) {
                            Rectangle().fill(PaperTheme.softLine).frame(height: 0.5)
                        }
                }
            }

            // Layer 2: Read-only Apple Calendar (EventKit) busy bands
            ForEach(dayEvents) { event in
                let top = metrics.yOffset(for: max(event.start, day.interval.start), on: day)
                let height = metrics.height(start: event.start, end: event.end, on: day)
                HStack(spacing: 6) {
                    Text(event.title)
                        .font(.editorialSans(11, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(shortTime(event.start))
                        .font(.organicMono(10))
                        .foregroundStyle(Color.inkSubtle)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: height, alignment: .top)
                .background(Color.surfaceMuted.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(PaperTheme.line, lineWidth: 0.5)
                )
                .padding(.horizontal, 4)
                .offset(y: top)
                .allowsHitTesting(false)
                .accessibilityIdentifier("eventkit-band-\(event.id)")
            }

            // Layer 3: Next WorkSession cards (Title + Time ONLY)
            ForEach(layout.blocks) { block in
                TimelineSessionCard(
                    block: block,
                    day: day,
                    dayIndex: index,
                    totalDays: days.count,
                    columnWidth: columnWidth,
                    task: tasksByID[block.session.taskId],
                    project: tasksByID[block.session.taskId]?.content.projectId.flatMap { projectsByID[$0] },
                    isOverlapping: overlappingSessionIDs.contains(block.session.id),
                    isDimmedContext: dimmedProjectFilter != nil && tasksByID[block.session.taskId]?.content.projectId != dimmedProjectFilter,
                    editable: canEditSession(block.session),
                    metrics: metrics,
                    zone: zone,
                    onTap: { inspectedSession = block.session },
                    onMove: { targetDayIndex, newStart, newEnd in
                        let clampedIndex = min(max(targetDayIndex, 0), days.count - 1)
                        let targetDay = days[clampedIndex]
                        let shifted = shiftDates(newStart, newEnd, from: day, to: targetDay)
                        onMoveSession?(block.session, shifted.start, shifted.end)
                    },
                    onResize: { newEnd in
                        onResizeSession?(block.session, newEnd)
                    }
                )
                #if os(macOS)
                .popover(isPresented: Binding(
                    get: { inspectedSession?.id == block.session.id },
                    set: { if !$0 { inspectedSession = nil } }
                )) {
                    sessionInspectorContent(for: block.session)
                        .frame(width: 300)
                }
                #endif
            }

            // Layer 4: MakeTime Ghost Previews
            ForEach(dayPreviews) { preview in
                let top = metrics.yOffset(for: max(preview.start, day.interval.start), on: day)
                let height = metrics.height(start: preview.start, end: preview.end, on: day)
                Group {
                    if height < 36 {
                        HStack(spacing: 4) {
                            Text(preview.title)
                                .font(.editorialSans(10.5, weight: .semibold))
                                .foregroundStyle(Color.warning)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(days.count >= 3 ? Self.compactShortTime(preview.start, zone: zone) : shortTime(preview.start))
                                .font(.organicMono(9.5, weight: .medium))
                                .foregroundStyle(Color.warning.opacity(0.85))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, height < 22 ? 0 : 2)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preview.title)
                                .font(.editorialSans(11, weight: .semibold))
                                .foregroundStyle(Color.warning)
                                .lineLimit(1)
                            Text(compactTimeRange(preview.start, preview.end))
                                .font(.organicMono(10))
                                .foregroundStyle(Color.warning.opacity(0.85))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: height < 36 ? .leading : .topLeading)
                .frame(height: height, alignment: height < 36 ? .center : .top)
                .background(Color.warningSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.warning, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                )
                .padding(.horizontal, 4)
                .offset(y: top)
                .allowsHitTesting(false)
                .accessibilityIdentifier("preview-block-\(preview.taskID.rawValue)")
            }

            // Live current-time indicator
            if isToday {
                TimelineView(.everyMinute) { context in
                    let y = metrics.yOffset(for: context.date, on: day)
                    HStack(spacing: 0) {
                        Circle()
                            .fill(Color.warning)
                            .frame(width: 7, height: 7)
                            .offset(x: -3.5)
                        Rectangle()
                            .fill(Color.warning)
                            .frame(height: 1.5)
                    }
                    .offset(y: max(0, y - 3.5))
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: metrics.totalHeight)
        .overlay(alignment: .leading) {
            if days.count > 1 {
                Rectangle().fill(PaperTheme.line).frame(width: 0.5)
            }
        }
        .dropDestination(for: String.self) { items, location in
            guard let id = items.first, let onDropTask else { return false }
            let minute = metrics.snappedMinute(forY: location.y)
            return onDropTask(id, day, minute)
        }
    }

    // MARK: - Preview Confirmation Bar

    private var previewConfirmationBar: some View {
        HStack(spacing: 12) {
            Text("Auto-plan preview: \(previewBlocks.count) session\(previewBlocks.count == 1 ? "" : "s")")
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(Color.canvas)

            Button("Discard") {
                onDiscardPreviews?()
            }
            .buttonStyle(.plain)
            .font(.editorialSans(13, weight: .medium))
            .foregroundStyle(Color.canvas.opacity(0.75))

            Button("Accept all") {
                onAcceptPreviews?()
            }
            .buttonStyle(.plain)
            .font(.editorialSans(13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.warning, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityIdentifier("timeline-accept-previews")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.inkPrimary, in: Capsule(style: .continuous))
        .shadow(color: PaperTheme.shadow, radius: 8, x: 0, y: 3)
    }

    // MARK: - Session Inspector Popover / Sheet

    @ViewBuilder
    private func sessionInspectorContent(for session: SessionProjection) -> some View {
        let task = tasksByID[session.taskId]
        let project = task?.content.projectId.flatMap { projectsByID[$0] }
        let palette = ProjectPalette(rawValue: project?.content.palette ?? "") ?? .slate
        let accent = PaperTheme.color(for: palette, isLight: colorScheme != .dark)
        let resolved: (start: Date, end: Date)? = {
            if case let .resolved(s, e, _) = session.timing { return (s.date, e.date) }
            return nil
        }()

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(accent).frame(width: 9, height: 9)
                Text(project?.content.title ?? "Inbox")
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                Spacer()
                Button {
                    inspectedSession = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.inkMuted)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(task?.content.title ?? "Work session")
                    .font(.literarySerif(18, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text(RepositoryWorkspaceModel.sessionText(session.timing, displayZone: zone))
                    .font(.organicMono(11))
                    .foregroundStyle(Color.inkSecondary)
            }

            Divider()

            VStack(spacing: 8) {
                if let task, task.content.recurrence == nil {
                    let isCompleted = task.content.status == .completed
                    Button {
                        inspectedSession = nil
                        onToggleTaskCompletion?(task)
                    } label: {
                        Text(isCompleted ? "Reopen task" : "Mark complete")
                            .font(.editorialSans(13, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .paperSurface(fill: Color.surfaceSuccess, stroke: PaperTheme.emphasisLine)
                    }
                    .buttonStyle(.plain)
                }

                if canEditSession(session), let resolved {
                    HStack {
                        Text("Duration")
                            .font(.editorialSans(12, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                        Spacer()
                        ForEach([30, 60, 90, 120], id: \.self) { minutes in
                            let currentMinutes = Int((resolved.end.timeIntervalSince(resolved.start) / 60).rounded())
                            let active = currentMinutes == minutes
                            Button {
                                inspectedSession = nil
                                onResizeSession?(session, resolved.start.addingTimeInterval(Double(minutes) * 60))
                            } label: {
                                Text(TaskEffort.label(Int64(minutes * 60)))
                                    .font(.organicMono(11, weight: .medium))
                                    .foregroundStyle(active ? Color.canvas : Color.inkPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(active ? Color.inkPrimary : Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .paperSurface(fill: Color.surface, stroke: PaperTheme.line)

                    Button {
                        inspectedSession = nil
                        onReplanSession?(session)
                    } label: {
                        Text("Find another time")
                            .font(.editorialSans(13, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    inspectedSession = nil
                    onEditSessionDetails?(session)
                } label: {
                    Text("Edit details…")
                        .font(.editorialSans(13, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
                }
                .buttonStyle(.plain)

                if canEditSession(session) {
                    Button(role: .destructive) {
                        inspectedSession = nil
                        onDeleteSession?(session)
                    } label: {
                        Text("Unschedule session")
                            .font(.editorialSans(13, weight: .medium))
                            .foregroundStyle(Color.destructive)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(Color.canvas)
    }

    // MARK: - Helpers

    private func shiftDates(_ start: Date, _ end: Date, from source: PlanningDay, to target: PlanningDay) -> (start: Date, end: Date) {
        let dayDelta = target.interval.start.timeIntervalSince(source.interval.start)
        let shiftedStart = start.addingTimeInterval(dayDelta)
        let shiftedEnd = end.addingTimeInterval(dayDelta)
        let clampedStart = min(max(shiftedStart, target.interval.start), target.interval.end.addingTimeInterval(-900))
        let duration = max(900, shiftedEnd.timeIntervalSince(shiftedStart))
        let clampedEnd = min(target.interval.end, clampedStart.addingTimeInterval(duration))
        return (clampedStart, clampedEnd)
    }

    private func bookedHours(on day: PlanningDay) -> Double {
        let seconds = sessions.reduce(0.0) { total, session in
            guard case let .resolved(s, e, _) = session.timing else { return total }
            let clippedStart = max(s.date, day.interval.start)
            let clippedEnd = min(e.date, day.interval.end)
            return total + max(0, clippedEnd.timeIntervalSince(clippedStart))
        }
        return seconds / 3600.0
    }

    private func formatHours(_ hours: Double) -> String {
        if hours.truncatingRemainder(dividingBy: 1) < 0.05 {
            return "\(Int(hours.rounded()))h"
        }
        return String(format: "%.1fh", hours)
    }

    private func hourLabel(_ hour: Int) -> String {
        let period = hour >= 12 ? "PM" : "AM"
        let displayHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour)
        return "\(displayHour) \(period)"
    }

    private func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone))
    }

    private func compactTimeRange(_ start: Date, _ end: Date) -> String {
        Self.compactRange(start, end, compact: days.count >= 3, zone: zone)
    }

    static func compactRange(_ start: Date, _ end: Date, compact: Bool, zone: TimeZone) -> String {
        guard compact else {
            let fmt = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
            return "\(start.formatted(fmt)) – \(end.formatted(fmt))"
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let sComp = cal.dateComponents([.hour, .minute], from: start)
        let eComp = cal.dateComponents([.hour, .minute], from: end)
        let sHour = sComp.hour ?? 0
        let sMin = sComp.minute ?? 0
        let eHour = eComp.hour ?? 0
        let eMin = eComp.minute ?? 0
        let sAM = sHour < 12
        let eAM = eHour < 12
        func formatPart(_ h: Int, _ m: Int, includeSuffix: Bool) -> String {
            let h12 = h % 12 == 0 ? 12 : h % 12
            let base = m == 0 ? "\(h12)" : String(format: "%d:%02d", h12, m)
            guard includeSuffix else { return base }
            return "\(base) \(h < 12 ? "AM" : "PM")"
        }
        return "\(formatPart(sHour, sMin, includeSuffix: sAM != eAM))–\(formatPart(eHour, eMin, includeSuffix: true))"
    }

    static func compactShortTime(_ date: Date, zone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let comp = cal.dateComponents([.hour, .minute], from: date)
        let h = comp.hour ?? 0
        let m = comp.minute ?? 0
        let h12 = h % 12 == 0 ? 12 : h % 12
        let suffix = h < 12 ? "a" : "p"
        return m == 0 ? "\(h12)\(suffix)" : String(format: "%d:%02d%@", h12, m, suffix)
    }
}

/// Interactive Layer 3 session card: displays Title + Time ONLY, supports drag + resize.
private struct TimelineSessionCard: View {
    let block: TimelineColumnSessionLayout.Block
    let day: PlanningDay
    let dayIndex: Int
    let totalDays: Int
    let columnWidth: CGFloat
    let task: TaskProjection?
    let project: ProjectProjection?
    let isOverlapping: Bool
    let isDimmedContext: Bool
    let editable: Bool
    let metrics: ScheduleLayoutMetrics
    let zone: TimeZone

    let onTap: () -> Void
    let onMove: (Int, Date, Date) -> Void
    let onResize: (Date) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @GestureState private var dragOffset: CGSize = .zero
    @GestureState private var resizeDeltaY: CGFloat = 0
    @State private var isHovered = false

    private var accentColor: Color {
        if isOverlapping { return Color.warning }
        let palette = ProjectPalette(rawValue: project?.content.palette ?? "") ?? .slate
        return PaperTheme.color(for: palette, isLight: colorScheme != .dark)
    }

    private var isCompleted: Bool { task?.content.status == .completed }
    private var isPast: Bool { block.end <= Date() }

    private var baseTop: CGFloat { metrics.yOffset(for: block.start, on: day) }
    private var baseHeight: CGFloat { metrics.height(start: block.start, end: block.end, on: day) }

    private var previewDeltaMinutes: Int {
        metrics.snappedDeltaMinutes(forTranslationY: dragOffset.height)
    }

    private var previewResizeMinutes: Int {
        metrics.snappedDeltaMinutes(forTranslationY: resizeDeltaY)
    }

    private var displayStart: Date {
        block.start.addingTimeInterval(Double(previewDeltaMinutes) * 60)
    }

    private var displayEnd: Date {
        let baseEnd = block.end.addingTimeInterval(Double(previewDeltaMinutes) * 60)
        return max(displayStart.addingTimeInterval(900), baseEnd.addingTimeInterval(Double(previewResizeMinutes) * 60))
    }

    private var activeHeight: CGFloat {
        let deltaH = CGFloat(previewResizeMinutes) / 60.0 * metrics.hourHeight
        let raw = max(15, baseHeight + deltaH)
        return raw.isFinite ? raw : 15
    }

    private var laneWidth: CGFloat {
        let usable = max(24, columnWidth - 8)
        let perLane = usable / CGFloat(max(block.totalLanes, 1))
        return max(20, perLane - 2)
    }

    private var laneXOffset: CGFloat {
        let usable = max(24, columnWidth - 8)
        let perLane = usable / CGFloat(max(block.totalLanes, 1))
        return 4 + CGFloat(block.lane) * perLane
    }

    var body: some View {
        let isDragging = dragOffset != .zero
        let isResizing = resizeDeltaY != 0

        ZStack(alignment: .bottom) {
            Group {
                if activeHeight < 34 {
                    HStack(spacing: 5) {
                        Text(task?.content.title ?? "Work session")
                            .font(.editorialSans(11, weight: .semibold))
                            .foregroundStyle(isCompleted ? Color.inkMuted : Color.inkPrimary)
                            .strikethrough(isCompleted, color: Color.inkMuted)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(shortTime(displayStart))
                            .font(.organicMono(9.5, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 6)
                    .padding(.vertical, 3)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task?.content.title ?? "Work session")
                            .font(.editorialSans(12, weight: .semibold))
                            .foregroundStyle(isCompleted ? Color.inkMuted : Color.inkPrimary)
                            .strikethrough(isCompleted, color: Color.inkMuted)
                            .lineLimit(activeHeight >= 44 ? 2 : 1)

                        Text(timeRangeText(displayStart, displayEnd))
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 7)
                    .padding(.vertical, 5)
                }
            }
            .frame(width: laneWidth, height: activeHeight, alignment: .topLeading)
            .background(isCompleted || isPast ? Color.surfaceMuted : Color.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(accentColor)
                    .frame(width: 3)
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isDragging || isResizing ? Color.selectionAccent : PaperTheme.line, lineWidth: isDragging || isResizing ? 1.2 : 0.5)
            )
            .shadow(color: PaperTheme.shadow, radius: isDragging ? 6 : 2, x: 0, y: isDragging ? 3 : 1)

            if editable && !block.clippedEnd {
                Capsule(style: .continuous)
                    .fill(Color.inkMuted.opacity(isHovered || isResizing ? 0.55 : 0.0))
                    .frame(width: 24, height: 3)
                    .padding(.bottom, 3)
                    .frame(width: laneWidth, height: 10, alignment: .bottom)
                    .contentShape(Rectangle())
                    .gesture(resizeGesture)
                    #if os(macOS)
                    .onHover { hovering in isHovered = hovering }
                    #endif
            }
        }
        .overlay(alignment: .top) {
            if isDragging || isResizing {
                Text(timeRangeText(displayStart, displayEnd))
                    .font(.organicMono(10, weight: .semibold))
                    .foregroundStyle(Color.canvas)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.inkPrimary, in: Capsule())
                    .offset(y: -22)
                    .allowsHitTesting(false)
            }
        }
        .opacity(isDimmedContext ? (colorScheme == .dark ? 0.56 : 0.48) : (isCompleted ? 0.6 : (isPast ? 0.78 : 1.0)))
        .offset(
            x: laneXOffset + dragOffset.width,
            y: baseTop + (CGFloat(previewDeltaMinutes) / 60.0 * metrics.hourHeight)
        )
        .onTapGesture(perform: onTap)
        .simultaneousGesture(moveGesture, including: editable ? .all : .none)
        .zIndex(isDragging || isResizing ? 20 : 5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-session-\(block.session.id.rawValue)")
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("NextTimelineGrid"))
            .updating($dragOffset) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                let deltaMin = metrics.snappedDeltaMinutes(forTranslationY: value.translation.height)
                let colShift = totalDays > 1 ? Int((value.translation.width / max(columnWidth, 40)).rounded()) : 0
                guard deltaMin != 0 || colShift != 0 else { return }
                let newStart = block.start.addingTimeInterval(Double(deltaMin) * 60)
                let newEnd = block.end.addingTimeInterval(Double(deltaMin) * 60)
                onMove(dayIndex + colShift, newStart, newEnd)
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("NextTimelineGrid"))
            .updating($resizeDeltaY) { value, state, _ in
                state = value.translation.height
            }
            .onEnded { value in
                let deltaMin = metrics.snappedDeltaMinutes(forTranslationY: value.translation.height)
                guard deltaMin != 0 else { return }
                let candidateEnd = block.end.addingTimeInterval(Double(deltaMin) * 60)
                let clampedEnd = min(day.interval.end, max(block.start.addingTimeInterval(900), candidateEnd))
                onResize(clampedEnd)
            }
    }

    private func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone))
    }

    private func timeRangeText(_ start: Date, _ end: Date) -> String {
        MultiDayTimelineCanvas.compactRange(start, end, compact: totalDays >= 3, zone: zone)
    }
}
