import AppIntents

struct NextFocusFilterIntent: SetFocusFilterIntent, Sendable {
    static var title: LocalizedStringResource = "Set Active Focus Project"
    static var description = IntentDescription("Filters visible Next tasks to a specific project when a Focus mode is enabled.")

    @Parameter(title: "Project Title")
    var targetProject: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Focus Filter: \(targetProject ?? "All Projects")",
            subtitle: "Filters Next task views"
        )
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(
                name: .nextFocusFilterDidChange,
                object: targetProject
            )
        }
        return .result()
    }
}

extension Notification.Name {
    static let nextFocusFilterDidChange = Notification.Name("next.focusFilterDidChange")
}
