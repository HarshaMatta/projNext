import Foundation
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
