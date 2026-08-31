import Foundation

public enum WidgetKind: String, CaseIterable, Sendable {
    case today = "TodayWidget"
    case upNext = "UpNextWidget"
    case todayGlance = "TodayGlanceWidget"
    case nextEventLockScreen = "NextEventLockScreen"
    case taskProgressLockScreen = "TaskProgressLockScreen"
    case quickCapture = "QuickCaptureWidget"
}

public enum WidgetDeepLink: Equatable, Sendable {
    case todoToday(categoryID: String? = nil)
    case schedule(date: String)
    case capture
    case ai

    public var url: URL {
        var components = URLComponents()
        components.scheme = "next"
        switch self {
        case .todoToday(let categoryID):
            components.host = "todo"
            var items = [URLQueryItem(name: "filter", value: "today")]
            if let categoryID {
                items.append(URLQueryItem(name: "category", value: categoryID))
            }
            components.queryItems = items
        case .schedule(let date):
            components.host = "schedule"
            components.queryItems = [URLQueryItem(name: "date", value: date)]
        case .capture:
            components.host = "capture"
        case .ai:
            components.host = "ai"
        }
        return components.url!
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == "next",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased()
        else { return nil }

        switch host {
        case "todo":
            guard components.queryItems?.first(where: { $0.name == "filter" })?.value == "today" else {
                return nil
            }
            self = .todoToday(
                categoryID: components.queryItems?.first(where: { $0.name == "category" })?.value
            )
        case "schedule":
            guard let date = components.queryItems?.first(where: { $0.name == "date" })?.value,
                  !date.isEmpty
            else { return nil }
            self = .schedule(date: date)
        case "capture":
            self = .capture
        case "ai":
            self = .ai
        default:
            return nil
        }
    }
}
