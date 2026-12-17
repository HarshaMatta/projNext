import NextDomain
import SwiftUI

/// Paper-native interactive Gantt chart supporting 2-Week / Month zoom, direct bar drag/resize,
/// tap empty row track to place undated tasks, Bezier dependency links, and Bar Inspector editing.
struct ProjectGanttView: View {
    enum ZoomMode: String, CaseIterable {
        case twoWeeks = "2 Weeks"
        case month = "Month"

        var dayCount: Int { self == .twoWeeks ? 14 : 28 }
        var dayWidth: CGFloat { self == .twoWeeks ? 44 : 26 }
    }

    @ObservedObject var model: RepositoryWorkspaceModel
    @ObservedObject var ganttStore: ProjectGanttStore
    let project: ProjectProjection?
    let tickets: [ProjectWorkProjection.Ticket]
    let accent: Color
    var onEditProjectDates: (() -> Void)? = nil

    @Environment(\.timeZone) private var planningZone
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var zoom: ZoomMode = .twoWeeks
    @State private var anchorStart: DateOnly?
    @State private var showDependencies = true
    @State private var inspectedTaskID: DomainID?
    @State private var draggingTaskID: DomainID?
    @State private var dragShiftDays: Int = 0
    @State private var resizeMode: ResizeEdge?
    @State private var resizeDeltaDays: Int = 0

    private enum ResizeEdge {
        case leading, trailing
    }

    private let rowHeight: CGFloat = 44

    private func resolvedRailWidth(for availableWidth: CGFloat) -> CGFloat {
        if horizontalSizeClass == .compact { return 136 }
        return availableWidth >= 900 ? 248 : 148
    }

    var body: some View {
        let now = Date()
        let todayDate = (try? PlanningDay(containing: now, timeZone: planningZone))?.date ?? (try! DateOnly("2026-12-16"))
        let windowStart = resolvedWindowStart(today: todayDate)
        let days = (0..<zoom.dayCount).compactMap { offset -> PlanningDay? in
            guard let dateOnly = ProjectGanttStore.addingDays(offset, to: windowStart, zone: planningZone) else { return nil }
            return try? PlanningDay(dateOnly, timeZone: planningZone)
        }
        let contentHeight = 36 + CGFloat(tickets.count) * rowHeight
        let barsByTask: [DomainID: ResolvedGanttBar] = Dictionary(
            uniqueKeysWithValues: tickets.map { ($0.task.id, ganttStore.resolvedBar(for: $0.task, sessions: $0.sessions, zone: planningZone)) }
        )

        VStack(alignment: .leading, spacing: 10) {
            toolbar(windowStart: windowStart, days: days, todayDate: todayDate)

            if tickets.isEmpty {
                emptyState
            } else {
                ScrollView([.vertical], showsIndicators: true) {
                    GeometryReader { geo in
                        let railWidth = resolvedRailWidth(for: geo.size.width)
                        let availableGrid = max(0, geo.size.width - railWidth)
                        let minDay: CGFloat = zoom == .twoWeeks ? 28 : 26
                        let fitted = floor(availableGrid / CGFloat(max(days.count, 1)))
                        let rawDayWidth = max(minDay, fitted)
                        let dayWidth = rawDayWidth.isFinite ? rawDayWidth : minDay
                        let totalGridWidth = CGFloat(max(days.count, 1)) * dayWidth

                        HStack(alignment: .top, spacing: 0) {
                            leftTaskRail(railWidth: railWidth)
                            ScrollView(.horizontal, showsIndicators: true) {
                                ZStack(alignment: .topLeading) {
                                    VStack(spacing: 0) {
                                        dayHeaderStrip(days: days, todayDate: todayDate, dayWidth: dayWidth)
                                        timelineRowsGrid(
                                            days: days,
                                            windowStart: windowStart,
                                            dayWidth: dayWidth,
                                            barsByTask: barsByTask,
                                            todayDate: todayDate
                                        )
                                    }

                                    if showDependencies {
                                        dependencyArrows(
                                            windowStart: windowStart,
                                            dayCount: days.count,
                                            dayWidth: dayWidth,
                                            barsByTask: barsByTask
                                        )
                                    }
                                }
                                .frame(width: totalGridWidth)
                            }
                        }
                    }
                    .frame(height: contentHeight)
                }
                .paperCardStyle()
            }
        }
        #if os(macOS)
        .popover(item: inspectorBinding, arrowEdge: .trailing) { item in
            barInspector(taskID: item.id, todayDate: todayDate)
                .frame(width: 310)
        }
        #else
        .sheet(item: inspectorBinding) { item in
            barInspector(taskID: item.id, todayDate: todayDate)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        #endif
    }

    private struct InspectedTaskItem: Identifiable {
        let id: DomainID
    }

    private var inspectorBinding: Binding<InspectedTaskItem?> {
        Binding(
            get: { inspectedTaskID.map(InspectedTaskItem.init(id:)) },
            set: { inspectedTaskID = $0?.id }
        )
    }

    // MARK: - Toolbar

    private func toolbar(windowStart: DateOnly, days: [PlanningDay], todayDate: DateOnly) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button {
                    anchorStart = ProjectGanttStore.addingDays(-(zoom.dayCount / 2), to: windowStart, zone: planningZone)
                } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 26)
                }
                Button("Today") {
                    anchorStart = ProjectGanttStore.addingDays(-2, to: todayDate, zone: planningZone)
                }
                .font(.editorialSans(12, weight: .medium))
                .padding(.horizontal, 6)
                Button {
                    anchorStart = ProjectGanttStore.addingDays(zoom.dayCount / 2, to: windowStart, zone: planningZone)
                } label: {
                    Image(systemName: "chevron.right").frame(width: 26, height: 26)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.inkSecondary)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)

            HStack(spacing: 2) {
                ForEach(ZoomMode.allCases, id: \.self) { mode in
                    Button(mode.rawValue) { zoom = mode }
                        .buttonStyle(.plain)
                        .font(.editorialSans(12, weight: zoom == mode ? .semibold : .medium))
                        .foregroundStyle(zoom == mode ? Color.inkPrimary : Color.inkMuted)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(zoom == mode ? Color.surfaceElevated : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityIdentifier("gantt-zoom-\(mode.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                }
            }
            .padding(2)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)

            Spacer(minLength: 0)

            if let onEditProjectDates {
                Button(action: onEditProjectDates) {
                    Label("Project dates", systemImage: "calendar")
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gantt-project-dates")
            }

            Text("Device-local")
                .font(.organicMono(10, weight: .medium))
                .foregroundStyle(Color.inkMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                .accessibilityIdentifier("gantt-local-badge")

            Button {
                showDependencies.toggle()
            } label: {
                Label("Links", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(showDependencies ? Color.inkPrimary : Color.inkMuted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .paperSurface(
                        fill: showDependencies ? Color.surfaceAccentSelected : Color.surfaceMuted,
                        stroke: showDependencies ? Color.selectionAccent : PaperTheme.line
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gantt-toggle-dependencies")
        }
    }

    // MARK: - Left Task Rail

    private func leftTaskRail(railWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tasks")
                    .font(.editorialSans(11, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(width: railWidth, height: 36)
            .background(Color.surfaceMuted)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PaperTheme.line).frame(height: 0.5)
            }

            ForEach(tickets) { ticket in
                Button {
                    inspectedTaskID = ticket.task.id
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(ticket.task.content.status == .completed ? Color.inkSubtle : accent)
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ticket.task.content.title)
                                .font(.editorialSans(12, weight: .medium))
                                .foregroundStyle(ticket.task.content.status == .completed ? Color.inkMuted : Color.inkPrimary)
                                .strikethrough(ticket.task.content.status == .completed)
                                .lineLimit(1)
                            if let est = ticket.task.content.estimateSeconds {
                                Text(UnscheduledPlanningSupport.formatShortDuration(Int(Double(est) / 60.0)))
                                    .font(.organicMono(10))
                                    .foregroundStyle(Color.inkMuted)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: railWidth, height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PaperTheme.softLine).frame(height: 0.5)
                }
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(PaperTheme.line).frame(width: 0.5)
        }
    }

    // MARK: - Day Header & Bar Track Grid

    private func dayHeaderStrip(days: [PlanningDay], todayDate: DateOnly, dayWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.date) { day in
                let isToday = day.date == todayDate
                VStack(spacing: 1) {
                    Text(day.interval.start.formatted(Date.FormatStyle(timeZone: planningZone).weekday(.narrow)))
                        .font(.editorialSans(9, weight: .semibold))
                        .foregroundStyle(isToday ? Color.warning : Color.inkMuted)
                    Text(day.interval.start.formatted(Date.FormatStyle(timeZone: planningZone).day()))
                        .font(.organicMono(11, weight: isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? Color.warning : Color.inkPrimary)
                }
                .frame(width: dayWidth, height: 36)
                .background(isToday ? Color.warningSurface : Color.surfaceMuted)
                .overlay(alignment: .leading) {
                    Rectangle().fill(PaperTheme.softLine).frame(width: 0.5)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(PaperTheme.line).frame(height: 0.5)
        }
    }

    private func timelineRowsGrid(
        days: [PlanningDay],
        windowStart: DateOnly,
        dayWidth: CGFloat,
        barsByTask: [DomainID: ResolvedGanttBar],
        todayDate: DateOnly
    ) -> some View {
        let todayOffset = ProjectGanttStore.dayDistance(from: windowStart, to: todayDate, zone: planningZone)

        return ZStack(alignment: .topLeading) {
            // Today hairline marker rendered behind task bars so labels remain sharp
            if todayOffset >= 0 && todayOffset < days.count {
                let x = (CGFloat(todayOffset) + 0.5) * dayWidth
                Rectangle()
                    .fill(Color.warning.opacity(0.65))
                    .frame(width: 1.5, height: CGFloat(tickets.count) * rowHeight)
                    .offset(x: x)
                    .allowsHitTesting(false)
                    .zIndex(-1)
            }

            VStack(spacing: 0) {
                ForEach(tickets) { ticket in
                    let bar = barsByTask[ticket.task.id]
                    let hasVisibleBar: Bool = {
                        guard let bar, let s = bar.start, let e = bar.end else { return false }
                        let sOff = ProjectGanttStore.dayDistance(from: windowStart, to: s, zone: planningZone)
                        let eOff = ProjectGanttStore.dayDistance(from: windowStart, to: e, zone: planningZone)
                        return min(days.count - 1, max(sOff, eOff)) >= max(0, sOff)
                    }()

                    ZStack(alignment: .leading) {
                        // Tap empty track to schedule/place this task onto that exact day
                        HStack(spacing: 0) {
                            ForEach(days, id: \.date) { day in
                                Color.clear
                                    .frame(width: dayWidth, height: rowHeight)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        ganttStore.setSpan(
                                            taskID: ticket.task.id,
                                            start: day.date,
                                            end: day.date,
                                            undoController: model.undoController
                                        )
                                    }
                                    .overlay(alignment: .leading) {
                                        Rectangle().fill(PaperTheme.softLine).frame(width: 0.5)
                                    }
                            }
                        }

                        if !hasVisibleBar {
                            Text("Tap day to schedule")
                                .font(.organicMono(10))
                                .foregroundStyle(Color.inkMuted.opacity(0.75))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(PaperTheme.line, style: StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
                                )
                                .padding(.leading, 10)
                                .allowsHitTesting(false)
                        }

                        if let bar, let barStart = bar.start, let barEnd = bar.end {
                            ganttBarView(
                                ticket: ticket,
                                bar: bar,
                                start: barStart,
                                end: barEnd,
                                windowStart: windowStart,
                                visibleCount: days.count,
                                dayWidth: dayWidth
                            )
                        }
                    }
                    .frame(height: rowHeight)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(PaperTheme.softLine).frame(height: 0.5)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func ganttBarView(
        ticket: ProjectWorkProjection.Ticket,
        bar: ResolvedGanttBar,
        start: DateOnly,
        end: DateOnly,
        windowStart: DateOnly,
        visibleCount: Int,
        dayWidth: CGFloat
    ) -> some View {
        let isDragging = draggingTaskID == ticket.task.id
        let shift = (isDragging && resizeMode == nil) ? dragShiftDays : 0
        let leadResize = (isDragging && resizeMode == .leading) ? resizeDeltaDays : 0
        let trailResize = (isDragging && resizeMode == .trailing) ? resizeDeltaDays : 0

        let rawStartOffset = ProjectGanttStore.dayDistance(from: windowStart, to: start, zone: planningZone) + shift + leadResize
        let rawEndOffset = ProjectGanttStore.dayDistance(from: windowStart, to: end, zone: planningZone) + shift + trailResize
        let normalizedEnd = max(rawStartOffset, rawEndOffset)

        let clippedStart = max(0, rawStartOffset)
        let clippedEnd = min(visibleCount - 1, normalizedEnd)

        if clippedEnd >= clippedStart {
            let spanDays = max(1, clippedEnd - clippedStart + 1)
            let x = CGFloat(clippedStart) * dayWidth + 3
            let width = max(18, CGFloat(spanDays) * dayWidth - 6)
            let fill = ticket.task.content.status == .completed ? Color.surfaceMuted : accent.opacity(bar.isExplicit ? 0.24 : 0.14)
            let border = ticket.task.content.status == .completed ? PaperTheme.line : accent.opacity(bar.isExplicit ? 0.85 : 0.45)

            HStack(spacing: 0) {
                // Leading resize handle
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 8, height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                draggingTaskID = ticket.task.id
                                resizeMode = .leading
                                resizeDeltaDays = Int((value.translation.width / dayWidth).rounded())
                            }
                            .onEnded { value in
                                let delta = Int((value.translation.width / dayWidth).rounded())
                                ganttStore.resizeBar(
                                    taskID: ticket.task.id,
                                    currentStart: start,
                                    currentEnd: end,
                                    leadingDeltaDays: delta,
                                    trailingDeltaDays: 0,
                                    zone: planningZone,
                                    undoController: model.undoController
                                )
                                draggingTaskID = nil
                                resizeMode = nil
                                resizeDeltaDays = 0
                            }
                    )

                Text(ticket.task.content.title)
                    .font(.editorialSans(11, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Trailing resize handle
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 8, height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                draggingTaskID = ticket.task.id
                                resizeMode = .trailing
                                resizeDeltaDays = Int((value.translation.width / dayWidth).rounded())
                            }
                            .onEnded { value in
                                let delta = Int((value.translation.width / dayWidth).rounded())
                                ganttStore.resizeBar(
                                    taskID: ticket.task.id,
                                    currentStart: start,
                                    currentEnd: end,
                                    leadingDeltaDays: 0,
                                    trailingDeltaDays: delta,
                                    zone: planningZone,
                                    undoController: model.undoController
                                )
                                draggingTaskID = nil
                                resizeMode = nil
                                resizeDeltaDays = 0
                            }
                    )
            }
            .frame(width: width, height: 26)
            .background(fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: bar.isExplicit ? [] : [4, 3]))
            )
            .offset(x: x)
            .onTapGesture {
                inspectedTaskID = ticket.task.id
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        draggingTaskID = ticket.task.id
                        resizeMode = nil
                        dragShiftDays = Int((value.translation.width / dayWidth).rounded())
                    }
                    .onEnded { value in
                        let delta = Int((value.translation.width / dayWidth).rounded())
                        ganttStore.shiftBar(
                            taskID: ticket.task.id,
                            currentStart: start,
                            currentEnd: end,
                            byDays: delta,
                            zone: planningZone,
                            undoController: model.undoController
                        )
                        draggingTaskID = nil
                        dragShiftDays = 0
                    }
            )
            .accessibilityIdentifier("gantt-bar-\(ticket.task.id.rawValue)")
        }
    }

    // MARK: - Bezier Dependency Arrows

    private func dependencyArrows(
        windowStart: DateOnly,
        dayCount: Int,
        dayWidth: CGFloat,
        barsByTask: [DomainID: ResolvedGanttBar]
    ) -> some View {
        let rowIndexByTask = Dictionary(uniqueKeysWithValues: tickets.enumerated().map { ($0.element.task.id, $0.offset) })
        let headerOffset: CGFloat = 36

        return Canvas { context, _ in
            for ticket in tickets {
                guard let succRow = rowIndexByTask[ticket.task.id],
                      let succBar = barsByTask[ticket.task.id],
                      let succStart = succBar.start else { continue }
                let predecessors = ganttStore.record(for: ticket.task.id).dependsOnTaskIds
                for predID in predecessors {
                    guard let predRow = rowIndexByTask[predID],
                          let predBar = barsByTask[predID],
                          let predEnd = predBar.end else { continue }
                    let predDayOffset = ProjectGanttStore.dayDistance(from: windowStart, to: predEnd, zone: planningZone) + 1
                    let succDayOffset = ProjectGanttStore.dayDistance(from: windowStart, to: succStart, zone: planningZone)
                    guard predDayOffset >= 0 || succDayOffset >= 0 else { continue }

                    let startX = CGFloat(predDayOffset) * dayWidth - 3
                    let startY = headerOffset + (CGFloat(predRow) + 0.5) * rowHeight
                    let endX = CGFloat(succDayOffset) * dayWidth + 3
                    let endY = headerOffset + (CGFloat(succRow) + 0.5) * rowHeight
                    let midOffset = max(14, abs(endX - startX) * 0.4)

                    var path = Path()
                    path.move(to: CGPoint(x: startX, y: startY))
                    path.addCurve(
                        to: CGPoint(x: endX, y: endY),
                        control1: CGPoint(x: startX + midOffset, y: startY),
                        control2: CGPoint(x: endX - midOffset, y: endY)
                    )
                    context.stroke(path, with: .color(Color.inkSecondary.opacity(0.75)), lineWidth: 1.4)

                    var arrow = Path()
                    arrow.move(to: CGPoint(x: endX - 5, y: endY - 3.5))
                    arrow.addLine(to: CGPoint(x: endX, y: endY))
                    arrow.addLine(to: CGPoint(x: endX - 5, y: endY + 3.5))
                    context.stroke(arrow, with: .color(Color.inkSecondary.opacity(0.85)), lineWidth: 1.4)
                }
            }
        }
        .frame(width: CGFloat(max(dayCount, 1)) * dayWidth, height: headerOffset + CGFloat(tickets.count) * rowHeight)
        .allowsHitTesting(false)
    }

    // MARK: - Bar Inspector

    private func barInspector(taskID: DomainID, todayDate: DateOnly) -> some View {
        let ticket = tickets.first { $0.task.id == taskID }
        let bar = ticket.map { ganttStore.resolvedBar(for: $0.task, sessions: $0.sessions, zone: planningZone) }
        let record = ganttStore.record(for: taskID)
        let currentStart = bar?.start ?? todayDate
        let currentEnd = bar?.end ?? currentStart

        return VStack(alignment: .leading, spacing: 14) {
            Text(ticket?.task.content.title ?? "Timeline item")
                .font(.literarySerif(17, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            VStack(alignment: .leading, spacing: 8) {
                DatePicker(
                    "Start",
                    selection: Binding(
                        get: { (try? PlanningDay(currentStart, timeZone: planningZone).interval.start) ?? Date() },
                        set: { newDate in
                            if let d = try? PlanningDay(containing: newDate, timeZone: planningZone).date {
                                ganttStore.setSpan(taskID: taskID, start: d, end: ProjectGanttStore.later(d, currentEnd), undoController: model.undoController)
                            }
                        }
                    ),
                    displayedComponents: .date
                )

                DatePicker(
                    "End",
                    selection: Binding(
                        get: { (try? PlanningDay(currentEnd, timeZone: planningZone).interval.start) ?? Date() },
                        set: { newDate in
                            if let d = try? PlanningDay(containing: newDate, timeZone: planningZone).date {
                                ganttStore.setSpan(taskID: taskID, start: ProjectGanttStore.earlier(currentStart, d), end: d, undoController: model.undoController)
                            }
                        }
                    ),
                    displayedComponents: .date
                )
            }
            .font(.editorialSans(13))

            if tickets.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Depends on")
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(tickets.filter { $0.task.id != taskID }) { other in
                                let linked = record.dependsOnTaskIds.contains(other.task.id)
                                let allowed = linked || ganttStore.canAddDependency(taskID: taskID, predecessorID: other.task.id)
                                Button {
                                    ganttStore.toggleDependency(taskID: taskID, predecessorID: other.task.id, undoController: model.undoController)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: linked ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(linked ? accent : Color.inkMuted)
                                        Text(other.task.content.title)
                                            .font(.editorialSans(12))
                                            .foregroundStyle(allowed ? Color.inkPrimary : Color.inkSubtle)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 3)
                                }
                                .buttonStyle(.plain)
                                .disabled(!allowed)
                            }
                        }
                    }
                    .frame(maxHeight: 130)
                }
            }

            HStack {
                if bar?.isExplicit == true {
                    Button("Clear explicit span") {
                        ganttStore.clearSpan(taskID: taskID, undoController: model.undoController)
                    }
                    .buttonStyle(.plain)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.warning)
                }

                Spacer()

                Button("Done") { inspectedTaskID = nil }
                    .buttonStyle(.plain)
                    .font(.editorialSans(12, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
            }
        }
        .padding(16)
        .background(Color.canvas)
    }

    // MARK: - Helpers

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No tasks yet")
                .font(.literarySerif(17, weight: .medium))
                .foregroundStyle(Color.inkPrimary)
            Text("Add tasks in this project to map start/end bars and dependencies.")
                .font(.editorialSans(13))
                .foregroundStyle(Color.inkSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .paperCardStyle()
    }

    private func resolvedWindowStart(today: DateOnly) -> DateOnly {
        if let anchorStart { return anchorStart }
        if let start = project?.content.planning?.start { return start }
        return ProjectGanttStore.addingDays(-2, to: today, zone: planningZone) ?? today
    }
}
