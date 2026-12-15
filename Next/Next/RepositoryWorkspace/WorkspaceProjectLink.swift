import Foundation
import Combine
import NextCore
import NextDomain

enum WorkspaceProjectLink {
    static func project(in url: URL) -> DomainID? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "next", components.host == "project", components.user == nil,
              components.password == nil, components.port == nil, components.query == nil, components.fragment == nil,
              components.path.first == "/" else { return nil }
        return try? DomainID(String(components.path.dropFirst()))
    }

    static func url(for id: DomainID) -> URL? {
        var components = URLComponents()
        components.scheme = "next"
        components.host = "project"
        components.path = "/" + id.rawValue
        return components.url
    }
}

enum WorkspaceLaunchAction: Equatable {
    case today, schedule(DateOnly), capture, weekPlanning, assistant
    case project(DomainID)

    init?(url: URL) {
        if let id = WorkspaceProjectLink.project(in: url) { self = .project(id); return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.path.isEmpty, let widget = WidgetDeepLink(url: url) else { return nil }
        let items = components.queryItems ?? []
        guard Set(items.map(\.name)).count == items.count else { return nil }
        switch widget {
        case .todoToday:
            guard items.allSatisfy({ ["filter", "category"].contains($0.name) }) else { return nil }
            self = .today
        case let .schedule(raw):
            guard items.count == 1, let date = try? DateOnly(raw) else { return nil }
            self = .schedule(date)
        case .capture:
            guard items.isEmpty else { return nil }
            self = .capture
        case .ai:
            guard items.isEmpty else { return nil }
            self = .assistant
        }
    }
}

/// App Intents can finish before the root view or authenticated workspace exists.
@MainActor
final class WorkspaceIntentMailbox: ObservableObject {
    struct Request: Equatable {
        let action: WorkspaceLaunchAction
        let id = UUID()
    }

    static let shared = WorkspaceIntentMailbox()
    @Published private(set) var request: Request?

    func offer(_ action: WorkspaceLaunchAction) { request = Request(action: action) }

    func take(_ id: UUID) -> WorkspaceLaunchAction? {
        guard let request, request.id == id else { return nil }
        self.request = nil
        return request.action
    }
}
