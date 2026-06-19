import Foundation

@MainActor
final class ProjectAccentCatalog {
    static let shared = ProjectAccentCatalog()

    private var catalog: [String: ProjectPalette]

    init(catalog: [String: ProjectPalette] = [:]) {
        self.catalog = Dictionary(uniqueKeysWithValues: catalog.map { key, value in
            (Self.normalizedKey(for: key), value)
        })
    }

    func replaceCatalog(_ catalog: [String: ProjectPalette]) {
        self.catalog = Dictionary(uniqueKeysWithValues: catalog.map { key, value in
            (Self.normalizedKey(for: key), value)
        })
    }

    func setPalette(_ palette: ProjectPalette, for projectTitle: String) {
        catalog[Self.normalizedKey(for: projectTitle)] = palette
    }

    func palette(for projectTitle: String) -> ProjectPalette {
        catalog[Self.normalizedKey(for: projectTitle)] ?? .none
    }

    private static func normalizedKey(for projectTitle: String) -> String {
        projectTitle.normalizedWhitespace().lowercased()
    }
}
