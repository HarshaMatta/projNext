import Foundation
import Combine
import EventKit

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
        if #available(macOS 14.0, iOS 17.0, *) {
            isAccessGranted = status == .fullAccess
        } else {
            isAccessGranted = status == .authorized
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
