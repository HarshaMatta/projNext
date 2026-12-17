import Foundation
import Combine
import EventKit

struct ExternalCalendarEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

@MainActor
final class SystemCalendarService: ObservableObject, @unchecked Sendable {
    static let shared = SystemCalendarService()

    @Published private(set) var isAccessGranted = false
    /// Changes whenever Calendar.app reports that its event database changed.
    @Published private(set) var changeToken = UUID()
    private let eventStore = EKEventStore()
    private var changeObserver: NSObjectProtocol?

    init() {
        refreshAuthorizationState()
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: eventStore,
            queue: .main
        ) { [weak self] _ in
            guard let service = self else { return }
            Task { @MainActor in service.changeToken = UUID() }
        }
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    func refreshAuthorizationState() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let granted: Bool
        if #available(macOS 14.0, iOS 17.0, *) {
            granted = status == .fullAccess
        } else {
            granted = status == .authorized
        }
        if isAccessGranted != granted {
            isAccessGranted = granted
        }
    }

    func requestCalendarAccess() async -> Bool {
        do {
            if #available(macOS 14.0, iOS 17.0, *) {
                let granted = try await eventStore.requestFullAccessToEvents()
                self.isAccessGranted = granted
                return granted
            } else {
                let granted = try await eventStore.requestAccess(to: .event)
                self.isAccessGranted = granted
                return granted
            }
        } catch {
            self.isAccessGranted = false
            return false
        }
    }

    /// Read-only local UI events for timeline rendering. Never persisted or synced.
    func visibleEvents(in range: DateInterval) -> [ExternalCalendarEvent]? {
        guard isAccessGranted else { return nil }
        let predicate = eventStore.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return eventStore.events(matching: predicate).compactMap { event in
            guard !event.isAllDay, event.status != .canceled, event.availability != .free,
                  let start = event.startDate, let end = event.endDate else { return nil }
            let clippedStart = max(range.start, start)
            let clippedEnd = min(range.end, end)
            guard clippedStart < clippedEnd else { return nil }
            let rawID = event.eventIdentifier ?? event.calendarItemIdentifier
            let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ExternalCalendarEvent(
                id: "\(rawID)-\(Int(clippedStart.timeIntervalSince1970))",
                title: title.isEmpty ? "Calendar event" : title,
                start: clippedStart,
                end: clippedEnd
            )
        }.sorted { $0.start < $1.start }
    }

    /// The account workspace only receives occupied instants. Event titles, notes,
    /// identifiers and calendars never leave this method.
    func busyIntervals(in range: DateInterval) -> [DateInterval]? {
        refreshAuthorizationState()
        guard isAccessGranted else { return nil }
        let predicate = eventStore.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return eventStore.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, event.availability != .free,
                  let start = event.startDate, let end = event.endDate else { return nil }
            let clippedStart = max(range.start, start)
            let clippedEnd = min(range.end, end)
            return clippedStart < clippedEnd ? DateInterval(start: clippedStart, end: clippedEnd) : nil
        }.sorted { $0.start < $1.start }
    }

    /// Fetches external system calendar events for a list of ISO date strings ("yyyy-MM-dd")
    /// and maps them into non-persisted background ScheduleBlock items for display on the grid.
    func fetchExternalCalendarBlocks(for dates: [String]) async -> [String: [ScheduleBlock]] {
        guard isAccessGranted else { return [:] }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Calendar.current.timeZone

        var calendarBlocks: [String: [ScheduleBlock]] = [:]

        for dateStr in dates {
            guard let date = formatter.date(from: dateStr) else { continue }
            let startDate = Calendar.current.startOfDay(for: date)
            guard let endDate = Calendar.current.date(byAdding: .day, value: 1, to: startDate) else { continue }

            let predicate = eventStore.predicateForEvents(withStart: startDate, end: endDate, calendars: nil)
            let events = eventStore.events(matching: predicate)

            var blocks: [ScheduleBlock] = []
            for event in events where !event.isAllDay {
                // A predicate returns events which overlap this day. Clip them to
                // the visible day so overnight events do not create invalid ranges.
                let clippedStart = max(event.startDate, startDate)
                let clippedEnd = min(event.endDate, endDate)
                guard clippedEnd > clippedStart else { continue }
                let startComp = Calendar.current.dateComponents([.hour, .minute], from: clippedStart)
                let endComp = Calendar.current.dateComponents([.hour, .minute], from: clippedEnd)

                guard let sHour = startComp.hour, let sMin = startComp.minute,
                      let eHour = endComp.hour, let eMin = endComp.minute else { continue }

                let endHour = clippedEnd == endDate ? 24 : eHour
                let endMinute = clippedEnd == endDate ? 0 : eMin
                let interval = TimeIntervalBlock(
                    startHour: sHour,
                    startMinute: sMin,
                    endHour: endHour,
                    endMinute: endMinute
                )

                let eventID = event.eventIdentifier ?? event.calendarItemIdentifier
                let block = ScheduleBlock(
                    id: "calendar-\(eventID)-\(dateStr)",
                    title: "📅 \(event.title ?? "Event")",
                    interval: interval,
                    palette: .slate,
                    isCompleted: false,
                    isGhost: true
                )

                blocks.append(block)
            }

            if !blocks.isEmpty {
                calendarBlocks[dateStr] = blocks
            }
        }

        return calendarBlocks
    }
}

struct WorkspaceCalendarQuery: Equatable {
    let enabled: Bool
    let range: DateInterval?
    let revision: UUID
}

struct WorkspaceCalendarReading {
    let query: WorkspaceCalendarQuery
    let busy: [DateInterval]?

    @MainActor init(query: WorkspaceCalendarQuery, calendar: SystemCalendarService) {
        self.query = query
        if query.enabled, let range = query.range, range.duration <= 32 * 24 * 3600 {
            busy = calendar.busyIntervals(in: range)
        } else { busy = nil }
    }
}
