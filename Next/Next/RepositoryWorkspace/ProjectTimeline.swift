import SwiftUI
import NextDomain

enum ProjectTimelineEdge { case body, start, end }

struct ProjectTimeline<RowActions: View>: View {
    let rows: [ProjectWorkProjection.Ticket]
    let target: DateOnly?
    @Binding var firstDay: Date
    @Binding var selection: DomainID?
    let zone: TimeZone
    @ViewBuilder let rowActions: (ProjectWorkProjection.Ticket) -> RowActions
    let edit: (SessionProjection, TimeInterval, ProjectTimelineEdge) -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .body) private var rowHeight = 62.0

    private var dayCount: Int {
        #if os(macOS)
        7
        #else
        horizontalSizeClass == .compact ? 3 : 7
        #endif
    }
    private var dayWidth: CGFloat { dayCount == 3 ? 89 : 111 }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { page(-dayCount) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Previous dates")
                Button { firstDay = Date() } label: { Text("Today").frame(minHeight: 44) }
                    .accessibilityIdentifier("project-timeline-today")
                Button { page(dayCount) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Next dates")
                Spacer()
            }
            Text("Availability shows Next bookings only.").font(.caption).foregroundStyle(Color.inkSecondary)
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
                    ForEach(rows) { ticket in label(ticket) }
                }.frame(width: labelWidth)
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { ForEach(days, id: \.date) { day in heading(day) } }
                        ForEach(rows) { ticket in
                            HStack(spacing: 0) {
                                ForEach(days, id: \.date) { day in cell(ticket, day: day) }
                            }
                        }
                    }
                }
            }.background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func page(_ days: Int) {
        if let date = calendar.date(byAdding: .day, value: days, to: firstDay) { firstDay = date }
    }

    private func heading(_ day: PlanningDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(day.interval.start, format: Date.FormatStyle(timeZone: zone).weekday(.abbreviated)).font(.caption2)
            Text(day.interval.start, format: Date.FormatStyle(timeZone: zone).month(.abbreviated).day()).font(.caption.bold())
            if target == day.date {
                Label("Target", systemImage: "flag.fill").font(.caption2).foregroundStyle(Color.inkPrimary)
                    .accessibilityIdentifier("project-timeline-target")
            }
        }.lineLimit(1)
            .frame(width: dayWidth, height: rowHeight, alignment: .center)
            .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 1) }
    }

    private func label(_ ticket: ProjectWorkProjection.Ticket) -> some View {
        HStack(spacing: 2) {
            Button { selection = ticket.id } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.task.content.title).font(.caption.bold()).lineLimit(2)
                    Text(coverage(ticket)).font(.caption2).lineLimit(2).foregroundStyle(Color.inkSecondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).accessibilityLabel(ticket.task.content.title + ", " + coverage(ticket))
            if dayCount > 3 { rowActions(ticket) }
        }.padding(.horizontal, 6)
            .frame(height: rowHeight)
            .background(selection == ticket.id ? Color.surfaceAccentSelected : Color.clear)
            .overlay(alignment: .top) { Rectangle().fill(.quaternary).frame(height: 1) }
    }

    private func coverage(_ ticket: ProjectWorkProjection.Ticket) -> String {
        if ticket.disputed > 0 { return "Overlapping bookings" }
        if ticket.completed { return "Completed" }
        if ticket.booked <= 0 { return "Unscheduled" }
        if let remainder = ticket.unallocated { return remainder <= 0 ? "Covered" : "Partially booked" }
        return "Booked · effort unknown"
    }

    private func cell(_ ticket: ProjectWorkProjection.Ticket, day: PlanningDay) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(selection == ticket.id ? Color.surfaceAccentSelected : Color.clear)
            Rectangle().fill(.quaternary).frame(width: 1)
            Rectangle().fill(.quaternary).frame(height: 1)
            ForEach(ticket.sessions) { session in
                if case let .resolved(a, b, _) = session.timing, a.date < day.interval.end, b.date > day.interval.start {
                    let x = position(max(a.date, day.interval.start), day: day)
                    let end = position(min(b.date, day.interval.end), day: day)
                    block(session, width: end - x, day: day, clippedStart: a.date < day.interval.start, clippedEnd: b.date > day.interval.end,
                          disputed: ticket.disputed > 0)
                        .offset(x: x, y: rowHeight * 0.53)
                }
            }
            if let due = ticket.task.content.due { marker(due, day: day) }
        }
        .frame(width: dayWidth, height: rowHeight)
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

    private func block(_ session: SessionProjection, width: CGFloat, day: PlanningDay, clippedStart: Bool, clippedEnd: Bool, disputed: Bool) -> some View {
        let color: Color = disputed ? .orange : .accentColor
        let editable = session.pendingState == nil && session.localActionStatus == nil
        return Button { edit(session, 0, .body) } label: {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: width, height: 16)
        }.buttonStyle(.plain)
            .accessibilityLabel(disputed ? "Edit session, overlapping bookings" : "Edit work session")
            .accessibilityIdentifier("project-session-\(session.id.rawValue)")
            .gesture(drag(session, .body, day: day), including: editable ? .all : .none)
            .overlay(alignment: .leading) {
                if editable && width >= 16 && !clippedStart {
                    Rectangle().fill(.primary.opacity(0.12)).frame(width: 5, height: 16)
                        .gesture(drag(session, .start, day: day)).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                if editable && width >= 16 && !clippedEnd {
                    Rectangle().fill(.primary.opacity(0.12)).frame(width: 5, height: 16)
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
