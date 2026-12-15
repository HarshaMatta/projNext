import SwiftUI
import NextDomain

enum ProjectTimelineEdge { case body, start, end }

struct ProjectTimeline<RowActions: View>: View {
    let rows: [ProjectWorkProjection.Ticket]
    let target: DateOnly?
    let overlappingSessions: Set<DomainID>
    let includeCalendar: Bool
    @Binding var firstDay: Date
    @Binding var selection: DomainID?
    let zone: TimeZone
    @ViewBuilder let rowActions: (ProjectWorkProjection.Ticket) -> RowActions
    let edit: (SessionProjection, TimeInterval, ProjectTimelineEdge) -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 62
    @State private var focusedDay: DateOnly?
    @ObservedObject private var calendarService = SystemCalendarService.shared
    @State private var calendarReading: WorkspaceCalendarReading?
    private let sessionHeight: CGFloat = 16

    private struct RowLayout {
        let lanes: [DomainID: Int]
        let height: CGFloat
    }

    private var dayCount: Int {
        #if os(macOS)
        7
        #else
        horizontalSizeClass == .compact ? 3 : 7
        #endif
    }
    private var dayWidth: CGFloat { focusedDay == nil ? (dayCount == 3 ? 89 : 111) : 1728 }
    private var labelWidth: CGFloat { dayCount == 3 ? 120 : 184 }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    var body: some View {
        let days = (0..<dayCount).compactMap { step in
            calendar.date(byAdding: .day, value: step, to: firstDay).flatMap { try? PlanningDay(containing: $0, timeZone: zone) }
        }
        let shown = focusedDay.flatMap { date in try? PlanningDay(date, timeZone: zone) }.map { [$0] } ?? days
        let span = shown.first.flatMap { first in shown.last.map { DateInterval(start: first.interval.start, end: $0.interval.end) } }
        let query = WorkspaceCalendarQuery(enabled: includeCalendar, range: span, revision: calendarService.changeToken)
        let busy = calendarReading?.query == query ? calendarReading?.busy : nil
        let layouts = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, rowLayout($0)) })
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { page(focusedDay == nil ? -dayCount : -1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Previous dates")
                Button { firstDay = Date(); focusedDay = nil } label: { Text("Today").frame(minHeight: 44) }
                    .accessibilityIdentifier("project-timeline-today")
                Button { page(focusedDay == nil ? dayCount : 1) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Next dates")
                Spacer()
                if focusedDay != nil { Button("Show all days") { focusedDay = nil } }
            }
            Text(calendarStatus(busy))
                .font(.caption).foregroundStyle(Color.inkSecondary)
            if focusedDay == nil {
                Text("Select a date to resize or move sessions at a closer scale.")
                    .font(.caption2).foregroundStyle(Color.inkSecondary)
            }
            if dayCount == 3, let row = rows.first(where: { $0.id == selection }) {
                HStack {
                    Text(row.task.content.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer()
                    rowActions(row)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Text("Ticket").font(.caption.bold()).frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                        .padding(.leading, 6)
                    ForEach(rows) { ticket in label(ticket, height: layouts[ticket.id]?.height ?? rowHeight) }
                }.frame(width: labelWidth)
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { ForEach(shown, id: \.date) { day in heading(day) } }
                        ForEach(rows) { ticket in
                            HStack(spacing: 0) {
                                if let layout = layouts[ticket.id] {
                                    ForEach(shown, id: \.date) { day in cell(ticket, day: day, layout: layout, busy: busy ?? []) }
                                }
                            }
                        }
                    }
                }
            }.background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        }.task(id: query) { calendarReading = WorkspaceCalendarReading(query: query, calendar: calendarService) }
    }

    private func calendarStatus(_ busy: [DateInterval]?) -> String {
        guard includeCalendar else { return "Availability shows Next bookings only." }
        return busy == nil ? "Calendar availability is unavailable. Showing Next bookings." : "Gray bands show Apple Calendar busy time."
    }

    private func page(_ days: Int) {
        if let focusedDay, let day = try? PlanningDay(focusedDay, timeZone: zone),
           let date = calendar.date(byAdding: .day, value: days, to: day.interval.start),
           let next = try? PlanningDay(containing: date, timeZone: zone) {
            self.focusedDay = next.date
            firstDay = date
        } else if let date = calendar.date(byAdding: .day, value: days, to: firstDay) { firstDay = date }
    }

    private func heading(_ day: PlanningDay) -> some View {
        Button {
            focusedDay = focusedDay == nil ? day.date : nil
        } label: {
            VStack(alignment: focusedDay == nil ? .center : .leading, spacing: 4) {
                Text(day.interval.start, format: Date.FormatStyle(timeZone: zone).weekday(.abbreviated)).font(.caption2)
                Text(day.interval.start, format: Date.FormatStyle(timeZone: zone).month(.abbreviated).day()).font(.caption.bold())
                if target == day.date {
                    Label("Target", systemImage: "flag.fill").font(.caption2).foregroundStyle(Color.inkPrimary)
                }
            }.lineLimit(1).padding(.horizontal, 6)
                .frame(width: dayWidth, height: rowHeight, alignment: focusedDay == nil ? .center : .leading)
        }.buttonStyle(.plain)
            .accessibilityHint(focusedDay == nil ? "Show session editing scale" : "Show all days")
            .accessibilityIdentifier("project-timeline-date-\(day.date.rawValue)")
            .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 1) }
    }

    private func label(_ ticket: ProjectWorkProjection.Ticket, height: CGFloat) -> some View {
        HStack(spacing: 2) {
            Button { selection = ticket.id } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.task.content.title).font(.caption.bold()).lineLimit(2)
                    Text(coverage(ticket)).font(.caption2).lineLimit(2).foregroundStyle(Color.inkSecondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).accessibilityLabel(ticket.task.content.title + ", " + coverage(ticket))
            if dayCount > 3 { rowActions(ticket) }
        }.padding(.horizontal, 6)
            .frame(height: height)
            .background(selection == ticket.id ? Color.surfaceAccentSelected : Color.clear)
            .overlay(alignment: .top) { Rectangle().fill(.quaternary).frame(height: 1) }
    }

    private func coverage(_ ticket: ProjectWorkProjection.Ticket) -> String {
        if ticket.sessions.contains(where: { overlappingSessions.contains($0.id) }) { return "Overlapping bookings" }
        if ticket.completed { return "Completed" }
        if ticket.booked <= 0 { return "Unscheduled" }
        if let remainder = ticket.unallocated { return remainder <= 0 ? "Covered" : "Partially booked" }
        return "Booked · effort unknown"
    }

    private func rowLayout(_ ticket: ProjectWorkProjection.Ticket) -> RowLayout {
        let sessions = ticket.sessions.compactMap { session -> (DomainID, Date, Date)? in
            guard case let .resolved(start, end, _) = session.timing else { return nil }
            return (session.id, start.date, end.date)
        }.sorted { lhs, rhs in lhs.1 == rhs.1 ? lhs.0 < rhs.0 : lhs.1 < rhs.1 }
        var ends: [Date] = []
        var lanes: [DomainID: Int] = [:]
        for (id, start, end) in sessions {
            if let lane = ends.firstIndex(where: { $0 <= start }) {
                ends[lane] = end
                lanes[id] = lane
            } else {
                lanes[id] = ends.count
                ends.append(end)
            }
        }
        return RowLayout(lanes: lanes, height: rowHeight + CGFloat(max(0, ends.count - 1)) * (sessionHeight + 3))
    }

    private func cell(_ ticket: ProjectWorkProjection.Ticket, day: PlanningDay, layout: RowLayout, busy: [DateInterval]) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(selection == ticket.id ? Color.surfaceAccentSelected : Color.clear)
            Rectangle().fill(.quaternary).frame(width: 1)
            Rectangle().fill(.quaternary).frame(height: 1)
            ForEach(busy.indices, id: \.self) { index in
                let interval = busy[index]
                if interval.start < day.interval.end && interval.end > day.interval.start {
                    let from = position(max(interval.start, day.interval.start), day: day)
                    let to = position(min(interval.end, day.interval.end), day: day)
                    Rectangle().fill(Color.gray.opacity(0.2)).frame(width: to - from)
                        .offset(x: from).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            ForEach(ticket.sessions) { session in
                if case let .resolved(a, b, _) = session.timing, a.date < day.interval.end, b.date > day.interval.start {
                    let x = position(max(a.date, day.interval.start), day: day)
                    let end = position(min(b.date, day.interval.end), day: day)
                    block(session, title: ticket.task.content.title, width: end - x, day: day,
                          clippedStart: a.date < day.interval.start, clippedEnd: b.date > day.interval.end,
                          calendarConflict: busy.contains { $0.start < b.date && $0.end > a.date })
                        .offset(x: x, y: rowHeight * 0.53 + CGFloat(layout.lanes[session.id, default: 0]) * (sessionHeight + 3))
                }
            }
            if let due = ticket.task.content.due { marker(due, day: day) }
        }
        .frame(width: dayWidth, height: layout.height)
    }

    @ViewBuilder private func marker(_ due: DueValue, day: PlanningDay) -> some View {
        switch due {
        case let .date(date) where date == day.date:
            Label("Due", systemImage: "diamond.fill").font(.caption2).foregroundStyle(.orange).offset(x: 4, y: 7)
                .accessibilityLabel("Date-only deadline")
        case let .instant(instant) where instant.date >= day.interval.start && instant.date < day.interval.end:
            Image(systemName: "diamond.fill").foregroundStyle(.orange).font(.caption2)
                .offset(x: max(0, position(instant.date, day: day) - 5), y: 7)
                .accessibilityLabel("Deadline " + instant.date.formatted(date: .omitted, time: .shortened))
        default: EmptyView()
        }
    }

    private func position(_ date: Date, day: PlanningDay) -> CGFloat {
        dayWidth * date.timeIntervalSince(day.interval.start) / day.interval.duration
    }

    private func block(_ session: SessionProjection, title: String, width: CGFloat, day: PlanningDay,
                       clippedStart: Bool, clippedEnd: Bool, calendarConflict: Bool) -> some View {
        let disputed = overlappingSessions.contains(session.id)
        let color: Color = (disputed || calendarConflict) ? .orange : .accentColor
        let canDrag = focusedDay != nil && session.pendingState == nil && session.localActionStatus == nil
        let timing: String
        if case let .resolved(start, end, _) = session.timing {
            let style = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)
            timing = start.date.formatted(style) + " to " + end.date.formatted(style)
        } else { timing = "Imported time" }
        return Button { edit(session, 0, .body) } label: {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: width, height: sessionHeight)
        }.buttonStyle(.plain)
            .accessibilityLabel("Edit \(title), \(timing)" + (disputed ? ", overlapping bookings" : "")
                                + (calendarConflict ? ", overlaps Apple Calendar busy time" : ""))
            .accessibilityIdentifier("project-session-\(session.id.rawValue)")
            .highPriorityGesture(drag(session, .body, day: day), including: canDrag ? .all : .none)
            .overlay(alignment: .leading) {
                if canDrag && width >= 16 && !clippedStart {
                    Rectangle().fill(.primary.opacity(0.12)).frame(width: 8, height: sessionHeight)
                        .gesture(drag(session, .start, day: day)).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                if canDrag && width >= 16 && !clippedEnd {
                    Rectangle().fill(.primary.opacity(0.12)).frame(width: 8, height: sessionHeight)
                        .gesture(drag(session, .end, day: day)).accessibilityHidden(true)
                }
            }
    }

    private func drag(_ session: SessionProjection, _ edge: ProjectTimelineEdge, day: PlanningDay) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            let seconds = value.translation.width / dayWidth * day.interval.duration
            let increment = (seconds / 900).rounded() * 900
            if increment != 0 { edit(session, increment, edge) }
        }
    }
}
