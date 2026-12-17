import SwiftUI
import NextDomain

struct WorkspaceDayLayout {
    struct Block: Identifiable {
        let session: SessionProjection
        let interval: DateInterval
        let lane: Int
        let clippedStart: Bool
        let clippedEnd: Bool
        var id: DomainID { session.id }
    }

    let day: PlanningDay
    let blocks: [Block]
    let laneCount: Int

    init(day: PlanningDay, sessions: [SessionProjection]) {
        self.day = day
        let visible = sessions.compactMap { session -> (SessionProjection, DateInterval)? in
            guard case let .resolved(start, end, _) = session.timing,
                  start.date < end.date, day.overlaps(session.timing) else { return nil }
            return (session, DateInterval(start: start.date, end: end.date))
        }.sorted {
            if $0.1.start == $1.1.start { return $0.0.id < $1.0.id }
            return $0.1.start < $1.1.start
        }
        // Reuse lanes when adjacent bookings meet at an exclusive end.
        var ends: [Date] = []
        blocks = visible.map { session, interval in
            let start = max(interval.start, day.interval.start)
            let end = min(interval.end, day.interval.end)
            let lane = ends.firstIndex(where: { $0 <= start }) ?? ends.count
            if lane == ends.count { ends.append(end) } else { ends[lane] = end }
            return Block(session: session, interval: DateInterval(start: start, end: end), lane: lane,
                         clippedStart: start > interval.start, clippedEnd: end < interval.end)
        }
        laneCount = ends.count
    }

    var hours: [Date] {
        stride(from: 0.0, to: day.interval.duration, by: 3600).map(day.interval.start.addingTimeInterval)
    }

    static func adjusted(start: Date, end: Date, shift: TimeInterval, edge: WorkspaceScheduleEdge) -> DateInterval? {
        let a = edge == .end ? start : start.addingTimeInterval(shift)
        let b = edge == .start ? end : end.addingTimeInterval(shift)
        return a < b ? DateInterval(start: a, end: b) : nil
    }
}

enum WorkspaceScheduleEdge { case body, start, end }

struct WorkspaceDaySchedule: View {
    let layout: WorkspaceDayLayout
    let titles: [DomainID: String]
    let overlaps: Set<DomainID>
    let openTaskIDs: Set<DomainID>
    let canAdjust: (SessionProjection) -> Bool
    let edit: (SessionProjection, TimeInterval, WorkspaceScheduleEdge) -> Void
    let replan: (SessionProjection) -> Void

    @ScaledMetric private var hourWidth = 76.0
    @ScaledMetric private var laneHeight = 42.0
    private var zone: TimeZone { layout.day.calendar.timeZone }
    private var time: Date.FormatStyle { .init(date: .omitted, time: .shortened, timeZone: zone) }

    private func position(_ instant: Date) -> CGFloat {
        hourWidth * instant.timeIntervalSince(layout.day.interval.start) / 3600
    }

    var body: some View {
        let height = CGFloat(max(layout.laneCount, 1)) * laneHeight
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(layout.hours, id: \.self) { instant in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hourLabel(instant)).font(.caption2).foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Rectangle().fill(.quaternary).frame(width: 1, height: height)
                            }
                            .frame(width: min(hourWidth, position(layout.day.interval.end) - position(instant)),
                                   alignment: .leading)
                            .id(instant)
                            .accessibilityHidden(true)
                        }
                    }
                    ForEach(layout.blocks) { value in
                        block(value)
                            .offset(x: position(value.interval.start), y: 22 + CGFloat(value.lane) * laneHeight)
                    }
                }
                .frame(width: position(layout.day.interval.end), height: height + 22, alignment: .topLeading)
            }
            .task(id: layout.day.date) {
                let first = layout.blocks.first?.interval.start
                if let hour = layout.hours.last(where: { $0 <= (first ?? layout.day.interval.start.addingTimeInterval(8 * 3600)) }) {
                    proxy.scrollTo(hour, anchor: .leading)
                }
            }
        }
        .accessibilityIdentifier("workspace-day-schedule")
    }

    private func hourLabel(_ instant: Date) -> String {
        let label = instant.formatted(time)
        guard layout.hours.contains(where: { $0 != instant && $0.formatted(time) == label }) else { return label }
        return label + " " + (zone.abbreviation(for: instant) ?? "")
    }

    private func block(_ value: WorkspaceDayLayout.Block) -> some View {
        let session = value.session
        let title = titles[session.taskId] ?? "Task"
        let width = position(value.interval.end) - position(value.interval.start)
        let overlap = overlaps.contains(session.id)
        let editable = canAdjust(session)
        let timing = RepositoryWorkspaceModel.sessionText(session.timing, displayZone: zone)
        return Button { edit(session, 0, .body) } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .frame(width: width, height: laneHeight - 3, alignment: .leading)
                .clipped()
                .background((overlap ? Color.orange : .accentColor).opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .leading) {
                    if overlap { Rectangle().fill(.orange).frame(width: 2).accessibilityHidden(true) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("schedule-block-\(session.id.rawValue)")
        .accessibilityLabel("\(title), \(timing)" + (overlap ? ", overlaps another booking" : ""))
        .accessibilityHint("Opens the date and time editor")
        .highPriorityGesture(drag(session, .body), including: editable ? .all : .none)
        .overlay(alignment: .leading) {
            if editable && !value.clippedStart && width >= 24 { handle(session, .start) }
        }
        .overlay(alignment: .trailing) {
            if editable && !value.clippedEnd && width >= 24 { handle(session, .end) }
        }
        .contextMenu {
            Button("Edit session") { edit(session, 0, .body) }
            if editable {
                Button("Move 15 minutes earlier") { edit(session, -900, .body) }
                Button("Move 15 minutes later") { edit(session, 900, .body) }
                Button("Extend by 15 minutes") { edit(session, 900, .end) }
                if openTaskIDs.contains(session.taskId) {
                    Button("Find another time") { replan(session) }
                }
            }
        }
    }

    private func handle(_ session: SessionProjection, _ edge: WorkspaceScheduleEdge) -> some View {
        Rectangle().fill(.primary.opacity(0.13)).frame(width: 7).gesture(drag(session, edge))
            .accessibilityHidden(true)
    }

    private func drag(_ session: SessionProjection, _ edge: WorkspaceScheduleEdge) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global).onEnded { gesture in
            guard abs(gesture.translation.width) > abs(gesture.translation.height) else { return }
            let delta = (gesture.translation.width / hourWidth * 4).rounded() * 900
            if delta != 0 { edit(session, delta, edge) }
        }
    }
}
