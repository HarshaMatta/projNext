import Foundation
import Combine
import EventKit

@MainActor
final class SystemCalendarService: ObservableObject, @unchecked Sendable {
    static let shared = SystemCalendarService()

    @Published private(set) var isAccessGranted = false
    private let eventStore = EKEventStore()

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
                let startComp = Calendar.current.dateComponents([.hour, .minute], from: event.startDate)
                let endComp = Calendar.current.dateComponents([.hour, .minute], from: event.endDate)

                guard let sHour = startComp.hour, let sMin = startComp.minute,
                      let eHour = endComp.hour, let eMin = endComp.minute else { continue }

                let interval = TimeIntervalBlock(
                    startHour: sHour,
                    startMinute: sMin,
                    endHour: eHour,
                    endMinute: eMin
                )

                let block = ScheduleBlock(
                    id: "calendar-\(event.eventIdentifier ?? UUID().uuidString)",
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
