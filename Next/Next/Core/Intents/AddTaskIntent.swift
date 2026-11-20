import AppIntents
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct AddTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Add Task to Inbox"
    static var description = IntentDescription("Creates an Inbox task directly in Next.")

    @Parameter(title: "Task Title")
    var taskTitle: String

    private let repositoryProvider: any RepositoryProviding

    init() {
        self.repositoryProvider = AppGroupRepositoryProvider.shared
    }

    init(repositoryProvider: any RepositoryProviding) {
        self.repositoryProvider = repositoryProvider
    }

    init(repository: any TaskRepository) {
        self.repositoryProvider = StaticRepositoryProvider(repository: repository)
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let trimmedTitle = try TaskInputValidator.validateTitle(taskTitle)
        let session = try await IntentRepositorySession.open(repositoryProvider)
        let repo = session.repository, snapshot = session.snapshot

        let newTaskId = try DomainID("local:task:\(UUID().uuidString)")
        let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
        let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
        let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))

        let taskData: JSONObject = [
            "title": .string(trimmedTitle),
            "descriptionMarkdown": .string(""),
            "projectId": .null,
            "due": .null
        ]

        let request = try MutationRequest(
            mutationId: mutationId,
            workspaceId: snapshot.binding.workspaceId,
            entityId: newTaskId,
            action: "create_task",
            expectedRevision: 0,
            data: taskData
        )

        try await session.stage(request, entryId: entryId, createdAt: nowInstant)
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo, expectedScope: session.widgetScope)
        try session.validate()
        return .result(value: newTaskId.rawValue, dialog: "Saved locally; synchronization pending. Open Next to sync.")
    }
}
