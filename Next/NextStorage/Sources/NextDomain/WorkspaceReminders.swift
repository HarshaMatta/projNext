import Foundation

public struct WorkspaceReminderPreferences: Codable, Equatable, Sendable {
    public var deadlines = false
    public var sessions = false
    public var mornings = false
    public var missedSessions = false

    public init() {}
    public var enabled: Bool { deadlines || sessions || mornings || missedSessions }
}

public struct WorkspaceReminder: Equatable, Sendable {
    public enum Kind: String, Sendable { case deadline, session, morning, checkIn }
    public let kind: Kind
    public let key: String
    public let fireAt: Date

    public static func reminders(snapshot: RepositorySnapshot, preferences: WorkspaceReminderPreferences,
                                 now: Date, zone: TimeZone, limit: Int = 48) -> [WorkspaceReminder] {
        guard preferences.enabled, limit > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let horizon = calendar.date(byAdding: .day, value: 7, to: now) else { return [] }
        let (allTasks, schedule) = snapshot.taskAndScheduleProjections()
        let tasks = allTasks.filter { $0.content.status == .open }
        let eligible = Set(tasks.filter { $0.pendingState != .permissionRequired && $0.pendingState != .conflict }.map(\.id))
        var reminders: [WorkspaceReminder] = []
        func append(_ kind: Kind, key: String, at fireAt: Date) {
            guard fireAt > now, fireAt <= horizon else { return }
            reminders.append(WorkspaceReminder(kind: kind, key: kind.rawValue + "." + key, fireAt: fireAt))
        }
        if preferences.deadlines {
            for task in tasks where eligible.contains(task.id) {
                switch task.content.due {
                case let .instant(value):
                    append(.deadline, key: task.id.rawValue, at: value.date)
                case let .date(date):
                    if let day = try? PlanningDay(date, timeZone: zone), let morning = day.instant(at: 9 * 60) {
                        append(.deadline, key: task.id.rawValue, at: morning)
                    }
                case nil: break
                }
            }
        }
        if preferences.sessions || preferences.missedSessions {
            for session in schedule.sessions where eligible.contains(session.taskId) {
                guard session.pendingState != .conflict, session.pendingState != .permissionRequired,
                      case let .resolved(start, end, _) = session.timing else { continue }
                if preferences.sessions { append(.session, key: session.id.rawValue, at: start.date) }
                if preferences.missedSessions { append(.checkIn, key: session.id.rawValue, at: end.date.addingTimeInterval(10 * 60)) }
            }
        }
        if preferences.mornings {
            let today = calendar.startOfDay(for: now)
            for offset in 0...7 {
                if let date = calendar.date(byAdding: .day, value: offset, to: today),
                   let day = try? PlanningDay(containing: date, timeZone: zone),
                   let morning = day.instant(at: 8 * 60) {
                    append(.morning, key: day.date.rawValue, at: morning)
                }
            }
        }
        return Array(reminders.sorted { $0.fireAt == $1.fireAt ? $0.key < $1.key : $0.fireAt < $1.fireAt }.prefix(limit))
    }
}
