import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct CreateTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Create Task"
    static var description = IntentDescription("Creates a new task in Next.")

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Project")
    var projectTitle: String?

    @Parameter(title: "Scheduled Date")
    var scheduledDate: String?

    @Parameter(title: "Scheduled Time")
    var scheduledTimeWindow: String?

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

    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog {
        let trimmedTitle = try TaskInputValidator.validateTitle(title)
        let validatedDate = try TaskInputValidator.validateDate(scheduledDate)
        let validatedTime = try TaskInputValidator.validateTimeWindow(scheduledTimeWindow)
        let validatedProjectName = try TaskInputValidator.validateProjectName(projectTitle)

        let session = try await IntentRepositorySession.open(repositoryProvider)
        let repo = session.repository, snapshot = session.snapshot
        if session.isAccountBound {
            guard ["General", "Inbox"].contains(where: { $0.caseInsensitiveCompare(validatedProjectName) == .orderedSame }),
                  validatedDate == nil, validatedTime == nil else {
                throw TaskIntentError.validationFailed("Open Next to set projects, deadlines or work sessions. Shortcuts capture adds one Inbox task.")
            }
        }

        var resolvedProjectId: DomainID?
        var resolvedProjectName = "General"

        if validatedProjectName != "General",
           validatedProjectName.caseInsensitiveCompare("Inbox") != .orderedSame {
            // Find existing project in snapshot
            for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
                if case let .project(content) = entity.visibleContent,
                   content.title.caseInsensitiveCompare(validatedProjectName) == .orderedSame {
                    resolvedProjectId = entity.id
                    resolvedProjectName = content.title
                    break
                }
            }
            if resolvedProjectId == nil {
                resolvedProjectName = validatedProjectName
            }
        }

        var dueJSON: JSONValue?
        if let validatedDate, !validatedDate.isEmpty {
            dueJSON = .object(["kind": .string("date"), "date": .string(validatedDate)])
        }

        let newTaskId = try DomainID("local:task:\(UUID().uuidString)")
        let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
        let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
        let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))

        let taskData: JSONObject = [
            "title": .string(trimmedTitle),
            "descriptionMarkdown": .string(""),
            "projectId": resolvedProjectId.map { .string($0.rawValue) } ?? .null,
            "due": dueJSON ?? .null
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

        let effectiveStatusString = (validatedDate != nil && !validatedDate!.isEmpty) ? "scheduled" : "active"
        let entity = TaskEntity(
            id: newTaskId.rawValue,
            title: trimmedTitle,
            project: resolvedProjectName,
            status: effectiveStatusString,
            isCompleted: false,
            scheduledDate: validatedDate,
            scheduledTimeWindow: validatedTime,
            synchronizationStatus: "pending"
        )

        try session.validate()
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo, expectedScope: session.widgetScope)
        try session.validate()
        return .result(value: entity, dialog: "Saved locally; synchronization pending. Open Next to sync.")
    }
}
